package io.shiori.nouveau.shiori

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.util.concurrent.atomic.AtomicReference

/** A provider can omit or understate the size. Read at most one extra byte. */
internal fun readSceneImage(
    input: InputStream,
    length: Long,
    limit: Int = 12 * 1024 * 1024,
): ByteArray? {
    if (length > limit) return null
    val output = ByteArrayOutputStream(if (length > 0) length.toInt() else 8192)
    val chunk = ByteArray(32 * 1024)
    while (true) {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
        val remaining = limit - output.size()
        val count = input.read(chunk, 0, minOf(chunk.size, remaining + 1))
        if (count < 0) return output.toByteArray()
        if (count == 0) throw IOException()
        if (count > remaining) return null
        output.write(chunk, 0, count)
    }
}

/** One temporary read grant. Never copy a selected image to disk or pass a name to Dart. */
internal class SceneImageHost(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        // Activity results can outlive an engine attachment. Give each dialog its own slot.
        private var sequence = 0
    }

    private class Request(val result: MethodChannel.Result) {
        val code = 43000 + (sequence++ and 1023)
        val cancellation = CancellationSignal()
        var reader: Thread? = null
    }

    private val channel = MethodChannel(messenger, "io.shiori.nouveau.shiori/scene_image")
    private val pending = AtomicReference<Request?>()
    private var attached = true

    init {
        channel.setMethodCallHandler { call, result ->
            when {
                call.method != "pick" -> result.notImplemented()
                !attached -> result.success(null)
                pending.get() != null -> result.error("busy", null, null)
                else -> pick(Request(result))
            }
        }
    }

    private fun pick(request: Request) {
        pending.set(request)
        val intent =
            Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("image/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png", "image/webp"))
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, request.code)
        } catch (_: Exception) {
            finish(request, error = "unavailable")
        }
    }

    fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        val request = pending.get() ?: return
        if (request.code != code || request.reader != null) return
        if (resultCode == Activity.RESULT_CANCELED) return finish(request)
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            return finish(request, error = "unavailable")
        }
        val reader = Thread({ read(request, uri) }, "shiori-scene-image")
        request.reader = reader
        reader.start()
    }

    private fun read(request: Request, uri: Uri) {
        val signal = request.cancellation
        val resolver = activity.contentResolver
        val bytes =
            try {
                val document =
                    resolver.openAssetFileDescriptor(uri, "r", signal) ?: throw IOException()
                document.use { file ->
                    signal.setOnCancelListener { runCatching { file.close() } }
                    file.createInputStream().use { readSceneImage(it, file.length) }
                }
            } catch (_: Exception) {
                return finish(request, error = "unavailable")
            }
        if (bytes == null) finish(request, error = "too_large") else finish(request, bytes)
    }

    private fun finish(request: Request, bytes: ByteArray? = null, error: String? = null) {
        // Result is thread safe. Encode large replies on the reader, and only
        // reply once even when the engine detaches while a read is finishing.
        if (!pending.compareAndSet(request, null)) return
        if (error == null) {
            request.result.success(bytes)
        } else {
            request.result.error(error, null, null)
        }
    }

    fun detach() {
        attached = false
        channel.setMethodCallHandler(null)
        val request = pending.getAndSet(null) ?: return
        request.reader?.interrupt()
        request.cancellation.cancel()
        request.result.success(null)
    }
}
