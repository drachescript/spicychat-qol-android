package uk.drache.spicychatqol

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import org.json.JSONArray
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

// App-owned, non-exported vault. Never return the passphrase or derived key to JS.
internal class PrivateSyncVault(private val context: Context) {
    private val alias = "dsq_private_sync_wrap_v1"
    private var cachedId = ""
    private var cachedSalt = ""
    private var cachedKey: SecretKey? = null
    private fun decode(s: String) = Base64.decode(s, Base64.NO_WRAP)
    private fun encode(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)
    private fun wrapKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }
    private fun idFile(id: String): AtomicFile {
        val parts = JSONArray(id.removePrefix("for-you:"))
        require(parts.length() == 3 && (0..1).all { parts.getString(it).length in 1..128 } &&
            parts.getString(2).matches(Regex("[a-f0-9]{64}")) && id.length <= 400)
        val hex = MessageDigest.getInstance("SHA-256").digest(id.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 255) }
        val dir = File(context.noBackupFilesDir, "private_sync_v1")
        check(dir.isDirectory || dir.mkdirs())
        return AtomicFile(File(dir, hex))
    }
    private fun password(file: AtomicFile, id: String): ByteArray {
        val data = file.readFully()
        require(data.size in 29..8192)
        return Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, wrapKey(), GCMParameterSpec(128, data.copyOfRange(0, 12)))
            updateAAD(id.toByteArray(Charsets.UTF_8))
            doFinal(data.copyOfRange(12, data.size))
        }
    }
    @Synchronized fun run(request: Map<*, *>): Map<String, Any> {
        val id = request["id"] as? String ?: error("Invalid vault id")
        val file = idFile(id)
        val action = request["action"] as? String ?: error("Invalid vault action")
        fun field(name: String, max: Int): String =
            (request[name] as? String ?: error("Missing field")).also { require(it.length <= max) }
        when (action) {
            "get" -> {
                if (!file.baseFile.exists()) return mapOf("ok" to true, "present" to false)
                password(file, id).fill(0)
                return mapOf("ok" to true, "present" to true)
            }
            "put" -> {
                val pass = field("password", 1024)
                require(pass.length >= 12)
                val plain = pass.toByteArray(Charsets.UTF_8)
                val data = try {
                    Cipher.getInstance("AES/GCM/NoPadding").run {
                        init(Cipher.ENCRYPT_MODE, wrapKey())
                        updateAAD(id.toByteArray(Charsets.UTF_8))
                        iv + doFinal(plain)
                    }
                } finally { plain.fill(0) }
                val stream = file.startWrite()
                try { stream.write(data); file.finishWrite(stream) } catch (e: Exception) { file.failWrite(stream); throw e }
                cachedKey = null
            }
            "delete" -> { file.delete(); cachedKey = null }
            "encrypt", "decrypt" -> {
                val saltText = field("salt", 24)
                val salt = decode(saltText)
                val nonce = decode(field("iv", 16))
                val aad = decode(field("aad", 1024))
                val input = decode(field("data", 48000))
                require(salt.size == 16 && nonce.size == 12 && aad.size <= 512 && input.size <= 36000)
                val scope = JSONArray(id.removePrefix("for-you:")).getString(2)
                val text = aad.toString(Charsets.UTF_8)
                // Accept only protocol AAD belonging to the enrolled key's scope.
                // In particular, record-shard and legacy chunk formats are distinct.
                val uuid = "[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}"
                val part = "(?:manifest:$uuid|shard:(?:[0-9]|1[0-8]))"
                val chunk = "$uuid:(?:[0-9]|1[0-8]):(?:[1-9]|1[0-9])"
                val fy = id.startsWith("for-you:")
                val accepted = if (fy) {
                    text == "qol-private-for-you-v1:$scope" ||
                        text.matches(Regex("qol-private-for-you-chunks-v2:$scope:$chunk")) ||
                        text.matches(Regex("qol-private-record-shards-v1:(?:forYou|forYouCausal):$scope:$part"))
                } else {
                    text.matches(Regex("qol-private-(?:scanner|persona-corrections|persona-library)-v1:$scope:$chunk")) ||
                        text.matches(Regex("qol-private-record-shards-v1:(?:scanner|scannerCausal|personaCorrectionsCausal):$scope:$part"))
                }
                require(accepted)
                if (cachedKey == null || cachedId != id || cachedSalt != saltText) {
                    val secret = password(file, id)
                    val chars = secret.toString(Charsets.UTF_8).toCharArray()
                    secret.fill(0)
                    val spec = PBEKeySpec(chars, salt, 600000, 256)
                    chars.fill('\u0000')
                    try {
                        val raw = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
                        cachedKey = SecretKeySpec(raw, "AES")
                        raw.fill(0)
                        cachedId = id
                        cachedSalt = saltText
                    } finally { spec.clearPassword() }
                }
                val data = Cipher.getInstance("AES/GCM/NoPadding").run {
                    init(if (action == "encrypt") Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
                        checkNotNull(cachedKey), GCMParameterSpec(128, nonce))
                    updateAAD(aad)
                    doFinal(input)
                }
                return mapOf("ok" to true, "data" to encode(data))
            }
            else -> error("Unknown vault action")
        }
        return mapOf("ok" to true)
    }
}
