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
    fun pipUpdatesDuringAnInterruptionCannotTakeFocusBackBeforePause() {
        assertTrue(focus.acquire())
        val original = listeners.single()
        original.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        // PiP mode, layout and aspect ratio updates can cross the pause
        // request before Dart has received it from the platform channel.
        repeat(3) { assertFalse(focus.acquire()) }
        original.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertFalse(focus.acquire())
        assertEquals(1, listeners.size)
        assertEquals(1, abandoned)
        assertEquals(1, interrupts)

        focus.abandon() // Flutter has acknowledged playing=false.
        assertTrue(focus.acquire())
        original.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        assertTrue(focus.acquire())
        assertEquals(2, listeners.size)
        assertEquals(1, interrupts)
    }

    @Test
    fun stoppingTheWindowDisarmsPendingAndDuplicateSnapshots() {
        focus.interruptPlayback()
        assertEquals(0, interrupts)
        assertTrue(focus.acquire())
        assertTrue(focus.playing)
        focus.interruptPlayback()
        focus.interruptPlayback()
        assertFalse(focus.playing)
        assertFalse(focus.acquire())
        assertEquals(1, listeners.size)
        assertEquals(1, abandoned)
        assertEquals(1, interrupts)
        focus.abandon()
        assertTrue(focus.acquire())
        assertTrue(focus.playing)
    }

    @Test
    fun aLostAudioServiceCanStillPauseAndRecover() {
        var unavailable = true
        val player = CinemaAudioFocus(
            request = {
                if (unavailable) throw IllegalStateException()
                ({ throw IllegalStateException() })
            },
            interrupt = { interrupts++ },
        )
        assertFalse(player.acquire())
        assertFalse(player.playing)
        assertEquals(1, interrupts)
        player.abandon()
        unavailable = false
        assertTrue(player.acquire())
        player.interruptPlayback()
        assertFalse(player.playing)
        assertEquals(2, interrupts)
    }

    @Test
    fun deniedAndObsoleteRequestsCannotInterruptANewEpisode() {
        allow = false
        assertFalse(focus.acquire())
        assertFalse(focus.acquire())
        assertFalse(focus.playing)
        assertEquals(1, listeners.size)
        assertEquals(1, interrupts)
        focus.abandon()
        assertEquals(0, abandoned)
        allow = true
        assertTrue(focus.acquire())
        focus.abandon()
        assertTrue(focus.acquire())
        listeners[0].onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        listeners[1].onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(1, interrupts)
        listeners.last().onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(2, interrupts)
        assertEquals(2, abandoned)
    }
}
