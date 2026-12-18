package com.anikumo.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object NasCredentialVault {
    private const val alias = "com.anikumo.app.nas-vault.v1"

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.anikumo.app/nas_vault").setMethodCallHandler { call, result ->
            try {
                val id = requireNotNull(call.argument<String>("id"))
                require(id.matches(Regex("[0-9a-f]{40}")))
                val file = AtomicFile(File(context.noBackupFilesDir, "nas-vault-$id"))
                when (call.method) {
                    "read" -> result.success(if (!file.baseFile.exists() &&
                        !File(file.baseFile.path + ".bak").exists()) null else decrypt(file.readFully()))
                    "write" -> {
                        val data = encrypt(requireNotNull(call.argument<String>("value")))
                        val stream = file.startWrite()
                        try {
                            stream.write(data)
                            file.finishWrite(stream)
                        } catch (error: Exception) {
                            file.failWrite(stream)
                            throw error
                        }
                        result.success(null)
                    }
                    "delete" -> {
                        file.delete()
                        check(!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("NAS_VAULT", "Credential vault unavailable", null)
            }
        }
    }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build())
            generateKey()
        }
    }

    private fun encrypt(value: String): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        check(cipher.iv.size == 12)
        return cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
    }

    private fun decrypt(bytes: ByteArray): String {
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
    }
}
