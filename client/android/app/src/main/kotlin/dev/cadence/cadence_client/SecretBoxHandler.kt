package dev.cadence.cadence_client

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object SecretBoxHandler : MethodChannel.MethodCallHandler {
    private const val ALIAS = "cadence_plugin_secret_box_v1"
    private const val STORE = "AndroidKeyStore"
    private const val MAX_BYTES = 64 * 1024
    private const val IV_BYTES = 12
    private const val TAG_BYTES = 16

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        store.getKey(ALIAS, null)?.let { return it as SecretKey }
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return generator.generateKey()
    }

    private fun seal(plaintext: String): String {
        val bytes = plaintext.encodeToByteArray(throwOnInvalidSequence = true)
        try {
            require(bytes.size <= MAX_BYTES)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
            val iv = cipher.iv
            check(iv.size == IV_BYTES)
            return Base64.encodeToString(iv + cipher.doFinal(bytes), Base64.NO_WRAP)
        } finally {
            bytes.fill(0)
        }
    }

    private fun unseal(ciphertext: String): String {
        val bytes = Base64.decode(ciphertext, Base64.NO_WRAP)
        require(bytes.size in (IV_BYTES + TAG_BYTES)..(IV_BYTES + TAG_BYTES + MAX_BYTES))
        require(Base64.encodeToString(bytes, Base64.NO_WRAP) == ciphertext)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, bytes, 0, IV_BYTES))
        val plaintext = cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES)
        try {
            return plaintext.decodeToString(throwOnInvalidSequence = true)
        } finally {
            plaintext.fill(0)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val value = try {
            when (call.method) {
                "seal" -> seal(requireNotNull(call.argument<String>("plaintext")))
                "unseal" -> unseal(requireNotNull(call.argument<String>("ciphertext")))
                else -> return result.notImplemented()
            }
        } catch (_: Exception) {
            return result.error("secret_storage_failed", "Secret storage failed", null)
        }
        result.success(value)
    }
}
