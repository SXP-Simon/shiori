package io.shiori.nouveau.shiori

import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class SceneImageHostTest {
    @Test
    fun acceptsUnknownLengthAndExactLimit() {
        val bytes = ByteArray(65537) { it.toByte() }
        for (length in listOf(-1L, 0L, bytes.size.toLong())) {
            assertArrayEquals(bytes, readSceneImage(bytes.inputStream(), length, bytes.size))
        }
    }

    @Test
    fun rejectsLargeDocumentsWithoutTrustingTheirDeclaredSize() {
        val stream = ByteArrayInputStream(ByteArray(100))
        assertNull(readSceneImage(stream, Long.MAX_VALUE, 32))
        assertEquals(100, stream.available())
        assertNull(readSceneImage(stream, 1, 32))
        assertEquals(67, stream.available())
    }

    @Test
    fun stopsOnDetachmentOrBrokenStreams() {
        val broken = object : InputStream() {
            override fun read(): Int = error("Unexpected single-byte read")
            override fun read(b: ByteArray, off: Int, len: Int): Int = 0
        }
        assertThrows(IOException::class.java) { readSceneImage(broken, -1) }
        try {
            Thread.currentThread().interrupt()
            assertThrows(InterruptedIOException::class.java) { readSceneImage(broken, -1) }
        } finally {
            Thread.interrupted()
        }
    }
}
