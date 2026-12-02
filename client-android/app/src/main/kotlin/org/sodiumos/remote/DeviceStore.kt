// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.sodiumos.remote.core.KeyStore
import java.io.File
import java.security.KeyStore as JavaKeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The core's storage. `device.key` (this phone's identity) is sealed with an AES key that never
 * leaves the Android Keystore (hardware-backed where the phone has it); `paired.json` holds only
 * public keys and names. Files live in no-backup storage, so no cloud backup carries them.
 */
class DeviceStore(context: Context) : KeyStore {
    private val dir = File(context.noBackupFilesDir, "remote").apply { mkdirs() }

    override fun load(name: String): ByteArray? {
        val f = file(name) ?: return null
        if (!f.exists()) return null
        val bytes = f.readBytes()
        return if (sealed(name)) runCatching { open(bytes) }.getOrNull() else bytes
    }

    override fun save(name: String, data: ByteArray): Boolean = runCatching {
        val f = file(name) ?: return false
        val tmp = File(f.path + ".tmp")
        tmp.writeBytes(if (sealed(name)) seal(data) else data)
        tmp.renameTo(f)
    }.getOrDefault(false)

    override fun remove(name: String) {
        file(name)?.delete()
    }

    /** Only plain file names: the core never asks for a path. */
    private fun file(name: String): File? =
        if (name.isEmpty() || name.contains('/') || name.startsWith(".")) null else File(dir, name)

    private fun sealed(name: String) = name.endsWith(".key")

    private fun key(): SecretKey {
        val ks = JavaKeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    /** IV (12 bytes), then the ciphertext and its tag. */
    private fun seal(data: ByteArray): ByteArray {
        val c = Cipher.getInstance(GCM)
        c.init(Cipher.ENCRYPT_MODE, key())
        return c.iv + c.doFinal(data)
    }

    private fun open(bytes: ByteArray): ByteArray {
        val c = Cipher.getInstance(GCM)
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        return c.doFinal(bytes, 12, bytes.size - 12)
    }

    private companion object {
        const val ALIAS = "sodium-remote-device"
        const val GCM = "AES/GCM/NoPadding"
    }
}
