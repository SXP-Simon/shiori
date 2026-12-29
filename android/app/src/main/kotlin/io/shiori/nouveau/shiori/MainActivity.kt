package io.shiori.nouveau.shiori

import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATES_CHANNEL = "io.shiori.nouveau.shiori/updates"
        private const val REQ_UNKNOWN_SOURCES = 42091
    }

    private class InstallRequest(
        val result: MethodChannel.Result,
        val path: String?,
        val expectedSha256: String?,
    )

    private var cinema: CinemaHost? = null
    private var documentPicker: DocumentPickerHost? = null
    private var aniListCredentials: AniListCredentials? = null
    private var clipboardProbe: ClipboardProbeHost? = null
    private var updatesChannel: MethodChannel? = null
    private var pendingInstall: InstallRequest? = null
    private var verifyExecutor: ExecutorService? = null

    private fun prepareContentLink(incoming: Intent) {
        when (incoming.action) {
            Intent.ACTION_SEND -> {
                if (incoming.type != "text/plain") return
                val shared = incoming.getCharSequenceExtra(Intent.EXTRA_TEXT)
                val link = ContentShareLink.extract(shared) ?: "shiori://anilist/search/anime"
                incoming.data = Uri.parse(link)
            }
            Intent.ACTION_VIEW -> {
                val data = incoming.data ?: return
                if (!ContentShareLink.isBangumiOrigin(data.scheme, data.host)) return
                // Leave AniList, including OAuth callbacks, to its existing handler.
                incoming.data = ContentShareLink.bangumiRoute(data.toString())?.let(Uri::parse)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        prepareContentLink(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        prepareContentLink(intent)
        super.onNewIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        aniListCredentials?.detach()
        aniListCredentials = AniListCredentials(flutterEngine.dartExecutor.binaryMessenger)
        clipboardProbe?.detach()
        clipboardProbe = ClipboardProbeHost(this, flutterEngine.dartExecutor.binaryMessenger)
        cinema?.detach()
        cinema = CinemaHost(this, flutterEngine.dartExecutor.binaryMessenger)
        documentPicker?.detach()
        documentPicker = DocumentPickerHost(this, flutterEngine.dartExecutor.binaryMessenger)
        verifyExecutor = Executors.newSingleThreadExecutor()
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATES_CHANNEL)
        updatesChannel = channel
        channel.setMethodCallHandler { call, result ->
            if (updatesChannel !== channel) {
                result.error("install_unavailable", "Activity detached", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "cacheDirectory" -> result.success(File(cacheDir, "updates").absolutePath)
                "install" -> {
                    if (pendingInstall != null) {
                        result.error("busy", "An installation request is already open", null)
                    } else {
                        pendingInstall =
                            InstallRequest(
                                result = result,
                                path = call.argument<String>("path"),
                                expectedSha256 = call.argument<String>("sha256"),
                            )
                        verifyAndInstall(allowPermissionRequest = true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        aniListCredentials?.detach()
        aniListCredentials = null
        clipboardProbe?.detach()
        clipboardProbe = null
        cinema?.detach()
        cinema = null
        documentPicker?.detach()
        documentPicker = null
        updatesChannel?.setMethodCallHandler(null)
        updatesChannel = null
        verifyExecutor?.shutdownNow()
        verifyExecutor = null
        val active = pendingInstall
        pendingInstall = null
        active?.result?.error("install_unavailable", "Activity detached", null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Suppress("DEPRECATION")
    private fun validateApk(request: InstallRequest): File {
        val root = File(cacheDir, "updates").canonicalFile
        val file = File(request.path ?: "").canonicalFile
        require(
            file.parentFile?.parentFile == root &&
                file.parentFile?.name?.startsWith("download-") == true &&
                file.isFile &&
                file.extension.equals("apk", ignoreCase = true),
        ) {
            "Invalid update APK path"
        }

        val expectedHash = request.expectedSha256?.trim()?.lowercase()
        if (!expectedHash.isNullOrEmpty()) {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { stream ->
                val buffer = ByteArray(65536)
                while (true) {
                    if (Thread.currentThread().isInterrupted) {
                        throw InterruptedException("Activity detached")
                    }
                    val count = stream.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            val actualHash = digest.digest().joinToString("") { "%02x".format(it) }
            require(actualHash == expectedHash) { "APK SHA-256 verification failed" }
        }

        val archive =
            packageManager.getPackageArchiveInfo(file.path, 0) ?: error("Cannot read APK metadata")
        require(archive.packageName == packageName) { "APK package name mismatch" }
        return file
    }

    private fun verifyAndInstall(allowPermissionRequest: Boolean) {
        val request = pendingInstall ?: return
        val executor = verifyExecutor
        if (executor == null || executor.isShutdown) {
            failInstall(IllegalStateException("Installer detached"))
            return
        }
        executor.execute {
            try {
                val validated = validateApk(request)
                runOnUiThread {
                    if (pendingInstall !== request) return@runOnUiThread
                    if (
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        if (!allowPermissionRequest) {
                            failInstall(
                                IllegalStateException("Installation permission was not granted"),
                            )
                            return@runOnUiThread
                        }
                        val permIntent =
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            )
                        @Suppress("DEPRECATION")
                        startActivityForResult(permIntent, REQ_UNKNOWN_SOURCES)
                    } else {
                        launchInstaller(validated)
                    }
                }
            } catch (error: Exception) {
                runOnUiThread {
                    if (pendingInstall === request) {
                        failInstall(error)
                    }
                }
            }
        }
    }

    private fun launchInstaller(file: File) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            val intent =
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            startActivity(intent)
            val result = pendingInstall?.result
            pendingInstall = null
            result?.success(null)
        } catch (error: Exception) {
            failInstall(error)
        }
    }

    private fun failInstall(error: Exception) {
        val result = pendingInstall?.result
        pendingInstall = null
        result?.error("install_unavailable", error.message, null)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        clipboardProbe?.onWindowFocusChanged(hasFocus)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        cinema?.userLeaving()
    }

    // A visible PiP activity is paused but started. Stop means the window
    // was dismissed, hidden (e.g. screen off), or entry was not allowed.
    override fun onStop() {
        if (!isChangingConfigurations) cinema?.interrupt()
        super.onStop()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        cinema?.modeChanged(isInPictureInPictureMode)
    }

    @Deprecated("Android activity permission flow delivers this callback")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        documentPicker?.onActivityResult(requestCode, resultCode, data)
        if (requestCode == CinemaHost.CREATE_PNG) {
            cinema?.documentSelected(if (resultCode == RESULT_OK) data?.data else null)
        }
        if (requestCode == REQ_UNKNOWN_SOURCES && pendingInstall != null) {
            verifyAndInstall(allowPermissionRequest = false)
        }
    }
}
