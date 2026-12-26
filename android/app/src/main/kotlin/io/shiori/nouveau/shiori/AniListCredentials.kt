package io.shiori.nouveau.shiori

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class AniListCredentials(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "io.shiori.nouveau.shiori/anilist_credentials"
        const val KEY_ALIAS = "io.shiori.nouveau.shiori.anilist.v1"
        const val KEYSTORE = "AndroidKeyStore"
        const val CIPHER = "AES/GCM/NoPadding"
        const val IV_BYTES = 12
        const val TAG_BYTES = 16
        const val OVERHEAD = IV_BYTES + TAG_BYTES
        const val MAX_BYTES = 64 * 1024

        // Old and new engines can briefly overlap during activity recreation.
        @Synchronized
        fun key(create: Boolean): SecretKey {
            val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
            val existing = store.getKey(KEY_ALIAS, null)
            if (existing != null) return existing as SecretKey
            check(create && !store.containsAlias(KEY_ALIAS))
            val spec =
                KeyGenParameterSpec.Builder(
                        KEY_ALIAS,
                        KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                    )
                    .setKeySize(256)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
                .apply { init(spec) }
                .generateKey()
        }
    }

    private val channel =
        MethodChannel(
            messenger,
            CHANNEL,
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )

    @Volatile private var attached = true

    init {
        channel.setMethodCallHandler(this)
    }

    fun detach() {
        attached = false
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val input = call.arguments as? ByteArray
        val output =
            try {
                require(attached && input != null)
                when (call.method) {
                    "protect" -> protect(input)
                    "unprotect" -> unprotect(input)
                    else -> return result.notImplemented()
                }
            } catch (_: Exception) {
                null
            } finally {
                input?.fill(0)
            }
        try {
            if (attached && output != null) {
                result.success(output)
            } else {
                result.error("unavailable", null, null)
            }
        } finally {
            // StandardMethodCodec has copied the reply into its envelope.
            output?.fill(0)
        }
    }

    // The sealed bytes are the provider-generated IV followed by ciphertext and tag.
    private fun protect(input: ByteArray): ByteArray {
        require(input.size in 1..(MAX_BYTES - OVERHEAD))
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
        val iv = cipher.iv
        check(iv.size == IV_BYTES)
        val encrypted = cipher.doFinal(input)
        check(encrypted.size == input.size + TAG_BYTES)
        return iv + encrypted
    }

    private fun unprotect(input: ByteArray): ByteArray {
        require(input.size in (OVERHEAD + 1)..MAX_BYTES)
        val cipher = Cipher.getInstance(CIPHER)
        val params = GCMParameterSpec(TAG_BYTES * 8, input, 0, IV_BYTES)
        cipher.init(Cipher.DECRYPT_MODE, key(create = false), params)
        return cipher.doFinal(input, IV_BYTES, input.size - IV_BYTES)
    }
}
