package io.shiori.nouveau.shiori

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.nextDown

/** The system step mutes audio by itself. Keep mpv audible when a hardware key unmutes it. */
internal fun musicVolumeStep(level: Double, maximum: Int): Pair<Int, Double> {
    require(level.isFinite() && maximum > 0)
    val target = level.coerceIn(0.0, 1.0)
    if (target <= 0.005) return 0 to 100.0
    // A normalized hardware step can round one ULP high (e.g. 7 / 25 * 25).
    val step = ceil((target * maximum).nextDown()).toInt().coerceIn(1, maximum)
    val gain = (target * maximum / step * 100.0).coerceIn(0.0, 100.0)
    return step to gain
}

/** Host-only parts of the native player. No broad storage access is needed. */
class CinemaHost(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val CREATE_PNG = 42092
        private const val CONTROL = "io.shiori.nouveau.shiori.PIP_CONTROL"
    }

    private val channel = MethodChannel(messenger, "io.shiori.nouveau.shiori/cinema")
    private val directory = File(activity.cacheDir, "cinema")
    private val writer = Executors.newSingleThreadExecutor()
    private var pending: Pair<File, MethodChannel.Result>? = null
    private var registered = false
    private var chinese = false
    private var playing = false
    private var autoEnter = false
    private var hint: Rect? = null
    private val focus = CinemaAudioFocus(
        activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager,
        ::interrupt,
    )
    private var originalBrightness: Float? = null
    private var ratio = Rational(16, 9)
    private val controls =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == CONTROL && inPip()) {
                    channel.invokeMethod("control", intent.getStringExtra("button"))
                }
            }
        }

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun inPip(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && activity.isInPictureInPictureMode

    private fun supported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "directory" -> result.success(directory.absolutePath)
                "save" -> save(File(requireNotNull(call.argument<String>("path"))), result)
                "supported" -> result.success(supported())
                "playback", "enter" -> {
                    val manual = call.method == "enter"
                    playing = call.argument<Boolean>("playing") == true
                    if (playing) {
                        if (!runCatching { focus.acquire() }.getOrDefault(false)) {
                            interrupt()
                            result.success(false)
                            return
                        }
                    } else {
                        focus.abandon()
                    }
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !supported()) {
                        result.success(false)
                        return
                    }
                    autoEnter = playing && call.argument<Boolean>("autoEnter") == true
                    val aspect = call.argument<Double>("aspect")
                    if (aspect != null) {
                        ratio = Rational((aspect.coerceIn(0.42, 2.38) * 1000).toInt(), 1000)
                    }
                    chinese = call.argument<Boolean>("chinese") == true
                    hint = sourceRect(call)
                    if (manual) {
                        result.success(enter())
                    } else {
                        refreshParams()
                        result.success(true)
                    }
                }
                "getBrightness" -> {
                    val current = activity.window.attributes.screenBrightness
                    val level =
                        if (current >= 0f) {
                            current.toDouble()
                        } else {
                            Settings.System.getInt(
                                activity.contentResolver,
                                Settings.System.SCREEN_BRIGHTNESS,
                                128,
                            ) / 255.0
                        }
                    result.success(level.coerceIn(0.01, 1.0))
                }
                "setBrightness" -> {
                    val value = (call.arguments as Number).toFloat().coerceIn(0.01f, 1.0f)
                    require(value.isFinite())
                    if (!inPip()) {
                        val lp = activity.window.attributes
                        if (originalBrightness == null) originalBrightness = lp.screenBrightness
                        lp.screenBrightness = value
                        activity.window.attributes = lp
                    }
                    result.success(null)
                }
                "resetBrightness" -> {
                    restoreBrightness()
                    result.success(null)
                }
                "getVolume", "setVolume" -> {
                    val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    if (audio.isVolumeFixed || max <= 0) {
                        result.success(null)
                        return
                    }
                    val cur = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                    if (call.method == "getVolume") {
                        result.success((cur.toDouble() / max).coerceIn(0.0, 1.0))
                    } else {
                        val level = (call.arguments as Number).toDouble()
                        val (step, gain) = musicVolumeStep(level, max)
                        if (step != cur) audio.setStreamVolume(AudioManager.STREAM_MUSIC, step, 0)
                        result.success(listOf(step.toDouble() / max, gain))
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            if (call.method == "enter") unregisterControls()
            result.error("cinema_unavailable", "Player action unavailable", null)
        }
    }

    // Android 12+ owns the Home gesture animation. Older versions need an
    // explicit request before the activity leaves the foreground.
    fun userLeaving() {
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
                autoEnter && playing && !inPip()
        ) {
            runCatching { enter() }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun enter(): Boolean {
        if (activity.isFinishing || activity.isDestroyed || inPip()) return false
        return activity.enterPictureInPictureMode(params(hint))
    }

    private fun refreshParams() {
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S || inPip()) && supported()
        ) {
            // PiP can be disabled by the user independently of audio focus.
            runCatching { activity.setPictureInPictureParams(params(hint)) }
        }
    }

    fun interrupt() {
        if (!playing) return
        autoEnter = false
        playing = false
        focus.abandon()
        refreshParams()
        channel.invokeMethod("interrupt", null)
    }

    private fun sourceRect(call: MethodCall): Rect? {
        val coordinates = call.argument<List<Int>>("sourceRect") ?: return null
        val size = call.argument<List<Int>>("viewSize") ?: return null
        if (coordinates.size != 4 || size.size != 2) return null
        val view =
            activity.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID) ?: return null
        val (width, height) = size
        // During rotation or multi-window resize Android and Dart may still be
        // laying out different sizes. Enter PiP without a stale crop in that case.
        if (
            !view.isShown || view.isLayoutRequested || view.width != width || view.height != height
        ) {
            return null
        }
        val (left, top, right, bottom) = coordinates
        val rect = Rect(left, top, right, bottom)
        val visible = Rect()
        if (rect.isEmpty || !view.getLocalVisibleRect(visible) || !visible.contains(rect))
            return null
        val aspect = ratio.toDouble()
        val rounding = 1 + aspect + rect.height() / 1000.0
        if (abs(rect.width().toDouble() - aspect * rect.height()) > rounding) return null
        // PiP expects physical pixels in the activity window. Android applies
        // the task's screen offset itself, including in split screen.
        val position = IntArray(2)
        view.getLocationInWindow(position)
        rect.offset(position[0], position[1])
        return rect
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun params(sourceRect: Rect? = null): PictureInPictureParams {
        fun action(code: Int, button: String, label: String, drawable: Int): RemoteAction {
            val intent = Intent(CONTROL).setPackage(activity.packageName).putExtra("button", button)
            val token =
                PendingIntent.getBroadcast(
                    activity,
                    code,
                    intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            return RemoteAction(Icon.createWithResource(activity, drawable), label, label, token)
        }

        val toggle =
            if (playing) {
                action(
                    1,
                    "pause",
                    if (chinese) "暂停" else "Pause",
                    android.R.drawable.ic_media_pause,
                )
            } else {
                action(1, "play", if (chinese) "播放" else "Play", android.R.drawable.ic_media_play)
            }
        return PictureInPictureParams.Builder()
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setAutoEnterEnabled(autoEnter)
                }
            }
            .setAspectRatio(ratio)
            .setSourceRectHint(sourceRect)
            .setActions(
                listOf(
                    action(
                        0,
                        "back",
                        if (chinese) "后退 10 秒" else "Back 10s",
                        android.R.drawable.ic_media_rew,
                    ),
                    toggle,
                    action(
                        2,
                        "forward",
                        if (chinese) "前进 10 秒" else "Forward 10s",
                        android.R.drawable.ic_media_ff,
                    ),
                )
            )
            .build()
    }

    private fun restoreBrightness() {
        val level = originalBrightness ?: return
        val lp = activity.window.attributes
        lp.screenBrightness = level
        activity.window.attributes = lp
        originalBrightness = null
    }

    fun modeChanged(active: Boolean) {
        if (active) {
            restoreBrightness()
            if (!registered) {
                ContextCompat.registerReceiver(
                    activity,
                    controls,
                    IntentFilter(CONTROL),
                    ContextCompat.RECEIVER_NOT_EXPORTED,
                )
                registered = true
            }
        }
        channel.invokeMethod("mode", active)
        if (!active) unregisterControls()
    }

    private fun unregisterControls() {
        if (!registered) return
        activity.unregisterReceiver(controls)
        registered = false
    }

    private fun save(input: File, result: MethodChannel.Result) {
        // Only forward files produced by a single capture in our private cache.
        val file = input.canonicalFile
        require(
            file.parentFile?.parentFile == directory.canonicalFile &&
                file.parentFile?.name?.startsWith("frame-") == true &&
                file.isFile &&
                file.name.matches(Regex("Shiori-[0-9-]+(-cc)?\\.png"))
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            write(file, null, result)
        } else if (pending != null) {
            result.error("busy", "A save dialog is already open", null)
        } else {
            val create =
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("image/png")
                    .putExtra(Intent.EXTRA_TITLE, file.name)
            activity.startActivityForResult(create, CREATE_PNG)
            pending = file to result
        }
    }

    fun documentSelected(uri: Uri?) {
        val (file, result) = pending ?: return
        pending = null
        if (uri == null) {
            result.success(false)
        } else {
            write(file, uri, result)
        }
    }

    private fun write(file: File, document: Uri?, result: MethodChannel.Result) {
        val resolver = activity.contentResolver
        writer.execute {
            var inserted: Uri? = null
            try {
                val uri =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && document == null) {
                        val values =
                            ContentValues().apply {
                                put(MediaStore.Images.Media.DISPLAY_NAME, file.name)
                                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                                put(
                                    MediaStore.Images.Media.RELATIVE_PATH,
                                    "${Environment.DIRECTORY_PICTURES}/Shiori",
                                )
                                put(MediaStore.Images.Media.IS_PENDING, 1)
                            }
                        requireNotNull(
                                resolver.insert(
                                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                                    values,
                                )
                            )
                            .also { inserted = it }
                    } else {
                        requireNotNull(document)
                    }
                require(uri.scheme == "content")
                requireNotNull(resolver.openOutputStream(uri, "w")).use { output ->
                    file.inputStream().use { it.copyTo(output) }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && inserted != null) {
                    val values =
                        ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                    check(resolver.update(uri, values, null, null) == 1)
                }
                result.success(true)
            } catch (_: Exception) {
                inserted?.let { runCatching { resolver.delete(it, null, null) } }
                result.error("save_failed", "Could not save screenshot", null)
            }
        }
    }

    fun detach() {
        autoEnter = false
        playing = false
        focus.abandon()
        refreshParams()
        restoreBrightness()
        unregisterControls()
        channel.setMethodCallHandler(null)
        pending?.second?.success(false)
        pending = null
        writer.shutdown()
    }
}
