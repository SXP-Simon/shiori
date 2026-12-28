package io.shiori.nouveau.shiori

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
 */
class ClipboardProbeHost(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    companion object {
        private const val CHANNEL = "io.shiori.nouveau.shiori/clipboard"
    }

    private val channel = MethodChannel(messenger, CHANNEL)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "probeText" -> result.success(probeText())
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel.setMethodCallHandler(null)
    }

    private fun probeText(): String? {
        val manager =
            context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                ?: return null
        val description = manager.primaryClipDescription ?: return null
        val hasText =
            description.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN) ||
                description.hasMimeType(ClipDescription.MIMETYPE_TEXT_HTML)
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
