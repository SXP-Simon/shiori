package io.shiori.nouveau.shiori

import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.AudioManager.OnAudioFocusChangeListener
import android.os.Build

/** Each grant carries the exact request to abandon. Android can deliver a
 * queued loss after a new episode has already requested focus. */
internal class CinemaAudioFocus(
    private val request: (OnAudioFocusChangeListener) -> (() -> Unit)?,
    private val interrupt: () -> Unit,
) {
    constructor(audio: AudioManager, interrupt: () -> Unit) :
        this({ listener -> audio.requestMovieFocus(listener) }, interrupt)

    private var listener: OnAudioFocusChangeListener? = null
    private var release: (() -> Unit)? = null
    private var awaitingPause = false

    val playing: Boolean get() = listener != null

    fun acquire(): Boolean {
        // PiP can send another playing=true snapshot while Dart is still
        // handling an interruption. Only playing=false acknowledges the loss.
        if (awaitingPause) return false
        if (listener != null) return true
        val next = object : OnAudioFocusChangeListener {
            override fun onAudioFocusChange(change: Int) {
                if (listener !== this || change >= 0) return
                interruptPlayback()
            }
        }
        release = try {
            request(next)
        } catch (_: RuntimeException) {
            null
        }
        if (release == null) {
            waitForPause()
            return false
        }
        listener = next
        return true
    }

    fun interruptPlayback() {
        if (playing) waitForPause()
    }

    private fun waitForPause() {
        awaitingPause = true
        releaseGrant()
        interrupt()
    }

    /** Called for the player's stopped/paused snapshot or engine detach. */
    fun abandon() {
        awaitingPause = false
        releaseGrant()
    }

    private fun releaseGrant() {
        val abandon = release
        listener = null
        release = null
        try {
            abandon?.invoke()
        } catch (_: RuntimeException) {
            // A disconnected audio service must not prevent pausing the video.
        }
    }
}

@Suppress("DEPRECATION")
private fun AudioManager.requestMovieFocus(listener: OnAudioFocusChangeListener): (() -> Unit)? {
    val gain = AudioManager.AUDIOFOCUS_GAIN
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
        val result = requestAudioFocus(listener, AudioManager.STREAM_MUSIC, gain)
        if (result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return null
        return { abandonAudioFocus(listener) }
    }
    val request =
        AudioFocusRequest.Builder(gain)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build()
            )
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener(listener)
            .build()
    if (requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return null
    return { abandonAudioFocusRequest(request) }
}
