package io.shiori.nouveau.shiori

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CinemaVolumeTest {
    @Test
    fun mutingOnlyUsesTheSystemSoVolumeKeysCanUnmute() {
        assertEquals(0 to 100.0, musicVolumeStep(0.0, 15))
        assertEquals(0 to 100.0, musicVolumeStep(0.003, 15))
        assertEquals(15 to 100.0, musicVolumeStep(1.5, 15))
    }

    @Test
    fun normalizedLevelsRoundTripWithoutRaisingTheSystemVolume() {
        for (maximum in listOf(7, 15, 25, 50, 100)) {
            for (step in 0..maximum) {
                assertEquals(step, musicVolumeStep(step.toDouble() / maximum, maximum).first)
            }
        }
    }

    @Test
    fun softwareGainPreservesFractionalSteps() {
        for (maximum in listOf(1, 7, 15, 25, 100)) {
            for (percent in 1..100) {
                val level = percent / 100.0
                val (step, gain) = musicVolumeStep(level, maximum)
                assertTrue(step in 1..maximum)
                assertTrue(gain > 0.0 && gain <= 100.0)
                assertEquals(level, step.toDouble() / maximum * gain / 100.0, 1e-10)
            }
        }
    }
}
