package dev.airdraft.airdraft_app

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class AirdraftCrypto(private val keyBytes: ByteArray) {
    private val keySpec = SecretKeySpec(keyBytes, "AES")
    private val random = SecureRandom()

    init {
        require(keyBytes.size == KEY_SIZE) { "AES-256 key must be 32 bytes, got ${keyBytes.size}" }
    }

    fun seal(plaintext: ByteArray): ByteArray {
        val nonce = ByteArray(NONCE_SIZE)
        random.nextBytes(nonce)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, keySpec, GCMParameterSpec(GCM_TAG_BITS, nonce))
        val ciphertext = cipher.doFinal(plaintext)
        val out = ByteArray(NONCE_SIZE + ciphertext.size)
        System.arraycopy(nonce, 0, out, 0, NONCE_SIZE)
        System.arraycopy(ciphertext, 0, out, NONCE_SIZE, ciphertext.size)
        return out
    }

    fun open(sealed: ByteArray): ByteArray {
        require(sealed.size > NONCE_SIZE + 16) { "Ciphertext too short" }
        val nonce = sealed.copyOfRange(0, NONCE_SIZE)
        val ciphertext = sealed.copyOfRange(NONCE_SIZE, sealed.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, keySpec, GCMParameterSpec(GCM_TAG_BITS, nonce))
        return cipher.doFinal(ciphertext)
    }

    companion object {
        const val KEY_SIZE = 32
        const val NONCE_SIZE = 12
        const val GCM_TAG_BITS = 128

        fun decodeKey(encoded: String): ByteArray {
            return Base64.getUrlDecoder().decode(encoded.trim())
        }

        fun roomToken(roomCode: String, encodedKey: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(("airdraft:v1:room:" + roomCode.trim() + ":" + encodedKey.trim()).toByteArray(Charsets.UTF_8))
            return digest.joinToString("") { "%02x".format(it) }
        }

        fun sha256Hex(bytes: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
            return digest.joinToString("") { "%02x".format(it) }
        }
    }
}
