package uk.drache.spicychatqol

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Local-only, account and exact conversation-bound draft storage. */
internal class ChatDraftVault(private val context: Context) {
    private val alias = "dsq_chat_draft_v1"
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }
    @Synchronized fun run(request: Map<*, *>): Map<String, Any> {
        val scope = request["scope"] as? String ?: error("Missing scope")
        val route = request["route"] as? String ?: error("Missing route")
        require(scope.matches(Regex("[a-f0-9]{64}")))
        require(route.matches(Regex("https://(?:www\\.)?spicychat\\.ai/chat/[A-Za-z0-9_-]{1,128}/[A-Za-z0-9_-]{1,128}/?")))
        val aad = "$scope|$route".toByteArray(Charsets.UTF_8)
        val name = MessageDigest.getInstance("SHA-256").digest(aad).joinToString("") { "%02x".format(it.toInt() and 255) }
        val dir = File(context.noBackupFilesDir, "chat_drafts_v1")
        check(dir.isDirectory || dir.mkdirs())
        val file = AtomicFile(File(dir, name))
        // A cleared composer is not a server-confirmed delivery. Suppress
        // automatic restore but keep the encrypted backup for manual recovery.
        val suppressed = File(dir, "$name.suppressed")
        return when (request["action"]) {
            "read" -> {
                if (!file.baseFile.exists() && !File(dir, "$name.bak").exists()) return mapOf("ok" to true, "text" to "")
                val bytes = file.readFully()
                require(bytes.size in 29..40028)
                val plain = Cipher.getInstance("AES/GCM/NoPadding").run {
                    init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
                    updateAAD(aad)
                    doFinal(bytes.copyOfRange(12, bytes.size))
                }
                try { mapOf("ok" to true, "text" to plain.toString(Charsets.UTF_8), "automaticAllowed" to !suppressed.exists()) } finally { plain.fill(0) }
            }
            "write" -> {
                val text = request["text"] as? String ?: error("Missing draft")
                require(text.length in 1..10000)
                // Refuse new entries at the bound rather than silently discard drafts.
                require(file.baseFile.exists() || (dir.list()?.count { it.matches(Regex("[a-f0-9]{64}")) } ?: 256) < 256)
                val plain = text.toByteArray(Charsets.UTF_8)
                val encrypted = try {
                    Cipher.getInstance("AES/GCM/NoPadding").run {
                        init(Cipher.ENCRYPT_MODE, key())
                        updateAAD(aad)
                        iv + doFinal(plain)
                    }
                } finally { plain.fill(0) }
                val stream = file.startWrite()
                try { stream.write(encrypted); file.finishWrite(stream) }
                catch (e: Exception) { file.failWrite(stream); throw e }
                // If this fails, retain conservative manual-only restoration.
                suppressed.delete()
                mapOf("ok" to true)
            }
            "suppress" -> {
                if (file.baseFile.exists() || File(dir, "$name.bak").exists()) {
                    check(suppressed.exists() || suppressed.createNewFile())
                }
                mapOf("ok" to true)
            }
            "clear" -> { file.delete(); suppressed.delete(); mapOf("ok" to true) }
            else -> error("Invalid draft action")
        }
    }
}
