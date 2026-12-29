package io.shiori.nouveau.shiori

import android.media.AudioManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CinemaAudioFocusTest {
    private val listeners = mutableListOf<AudioManager.OnAudioFocusChangeListener>()
    private var interrupts = 0
    private var abandoned = 0
    private var allow = true
    private val focus =
        CinemaAudioFocus(
            request = { listener ->
                listeners.add(listener)
                if (allow) ({ abandoned++ }) else null
            },
            interrupt = { interrupts++ },
        )

    @Test
    fun permanentTransientAndDuckLossPauseOnlyOnceAndGainNeverResumes() {
        val losses = listOf(
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
        )
        for ((index, change) in losses.withIndex()) {
            assertTrue(focus.acquire())
            assertTrue(focus.acquire())
            assertEquals(index + 1, listeners.size)
            val current = listeners.last()
            current.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
            assertEquals(index, interrupts)
            current.onAudioFocusChange(change)
            current.onAudioFocusChange(change)
            current.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
            focus.abandon()
            assertEquals(index + 1, interrupts)
            assertEquals(index + 1, abandoned)
        }
    }

    @Test
    fun deniedAndObsoleteRequestsCannotInterruptANewEpisode() {
        allow = false
        assertFalse(focus.acquire())
        focus.abandon()
        assertEquals(0, abandoned)
        allow = true
        assertTrue(focus.acquire())
        focus.abandon()
        assertTrue(focus.acquire())
        listeners[0].onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        listeners[1].onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(0, interrupts)
        listeners.last().onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(1, interrupts)
        assertEquals(2, abandoned)
    }
}
