package io.shiori.nouveau.shiori

import android.app.Activity
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.view.textclassifier.TextClassifier
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Inspects clipboard metadata via [ClipboardManager.getPrimaryClipDescription]
 * without reading clip contents, avoiding Android 12+ paste-access toast spam
 * and skipping sensitive clips (passwords / OTPs) or unchanged timestamps.
 *
 * Also bridges [Activity.onWindowFocusChanged] into Flutter so Android 10+
 * Recents / gesture-bar / floating-window transitions check the clipboard
 * immediately once the Activity actually regains window focus.
 */
class ClipboardProbeHost(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    companion object {
        private const val CHANNEL = "io.shiori.nouveau.shiori/clipboard"
        private const val PENDING_FOCUS = "pending_focus"
        private const val FOCUS_SETTLE_DELAY_MS = 80L
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private var detached = false
    private var pendingFocusRunnable: Runnable? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "probeText" -> result.success(probeText())
                else -> result.notImplemented()
            }
        }
    }

    fun onWindowFocusChanged(hasFocus: Boolean) {
        if (detached) return
        val decorView = activity.window?.decorView ?: return
        pendingFocusRunnable?.let(decorView::removeCallbacks)
        pendingFocusRunnable = null
        if (!hasFocus) return
        val runnable =
            Runnable {
                pendingFocusRunnable = null
                if (!detached && activity.hasWindowFocus()) {
                    channel.invokeMethod("windowFocused", null)
                }
            }
        pendingFocusRunnable = runnable
        decorView.postDelayed(runnable, FOCUS_SETTLE_DELAY_MS)
    }

    fun detach() {
        detached = true
        activity.window?.decorView?.let { view ->
            pendingFocusRunnable?.let(view::removeCallbacks)
        }
        pendingFocusRunnable = null
        channel.setMethodCallHandler(null)
    }

    private fun probeText(): String? {
        // Android 10+ denies clipboard access until the Activity owns window
        // focus (e.g. while Recents/gesture zoom animation is still running).
        if (!activity.hasWindowFocus()) return PENDING_FOCUS

        val manager =
            activity.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                ?: return null
        val description = manager.primaryClipDescription ?: return null
        val hasText =
            description.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN) ||
                description.hasMimeType(ClipDescription.MIMETYPE_TEXT_HTML) ||
                description.hasMimeType("text/*")
        if (!hasText) return null

        // API 33+: never read clips marked sensitive (passwords, OTPs, secrets).
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            description.extras?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE, false) == true
        ) {
            return null
        }

        // API 31+: when Android already classified a single non-URL entity
        // (phone, email, address, date, flight), skip without touching clip text.
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            description.classificationStatus == ClipDescription.CLASSIFICATION_COMPLETE &&
            description.getConfidenceScore(TextClassifier.TYPE_URL) <= 0f
        ) {
            val nonUrlConf =
                maxOf(
                    description.getConfidenceScore(TextClassifier.TYPE_PHONE),
                    description.getConfidenceScore(TextClassifier.TYPE_EMAIL),
                    description.getConfidenceScore(TextClassifier.TYPE_ADDRESS),
                    description.getConfidenceScore(TextClassifier.TYPE_DATE),
                    description.getConfidenceScore(TextClassifier.TYPE_DATE_TIME),
                    description.getConfidenceScore(TextClassifier.TYPE_FLIGHT_NUMBER),
                )
            if (nonUrlConf > 0.5f) return null
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ts = description.timestamp
            if (ts > 0L) return "a:$ts"
        }
        return "a:unknown"
    }
}
