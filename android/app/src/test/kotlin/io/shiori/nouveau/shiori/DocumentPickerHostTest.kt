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

class DocumentPickerHostTest {
    @Test
    fun formatsHaveIndependentNativeLimits() {
        assertEquals(12 shl 20, SelectedDocument.SCENE.limit)
        assertEquals(16 shl 20, SelectedDocument.EPUB.limit)
        assertEquals(32 shl 20, SelectedDocument.CBZ.limit)
        assertArrayEquals(
            arrayOf("image/jpeg", "image/png", "image/webp"),
            SelectedDocument.SCENE.mimeTypes,
        )
        for (document in listOf(SelectedDocument.EPUB, SelectedDocument.CBZ)) {
            assertEquals("application/*", document.type)
            val stream = ByteArrayInputStream(byteArrayOf(1))
            assertNull(readSelectedDocument(stream, document.limit + 1L, document.limit))
            assertEquals(1, stream.available())
        }
    }

    @Test
    fun acceptsUnknownLengthAndExactLimit() {
        val bytes = ByteArray(65537) { it.toByte() }
        for (length in listOf(-1L, 0L, bytes.size.toLong())) {
            assertArrayEquals(bytes, readSelectedDocument(bytes.inputStream(), length, bytes.size))
        }
    }

    @Test
    fun rejectsLargeDocumentsWithoutTrustingTheirDeclaredSize() {
        val stream = ByteArrayInputStream(ByteArray(100))
        assertNull(readSelectedDocument(stream, Long.MAX_VALUE, 32))
        assertEquals(100, stream.available())
        assertNull(readSelectedDocument(stream, 1, 32))
        assertEquals(67, stream.available())
    }

    @Test
    fun stopsOnDetachmentOrBrokenStreams() {
        val broken = object : InputStream() {
            override fun read(): Int = error("Unexpected single-byte read")
            override fun read(b: ByteArray, off: Int, len: Int): Int = 0
        }
        assertThrows(IOException::class.java) { readSelectedDocument(broken, -1, 32) }
        try {
            Thread.currentThread().interrupt()
            assertThrows(InterruptedIOException::class.java) { readSelectedDocument(broken, -1, 32) }
        } finally {
            Thread.interrupted()
        }
    }
}
