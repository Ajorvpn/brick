// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale

/**
 * Pure verification helpers used by [AppUpdaterHostApiImpl.verifyApk].
 *
 * Free of Android framework calls so host-JVM tests exercise the exact
 * hashing, signer-pin, package, and version rules without a device.
 */
internal object ApkVerificationLogic {
    /** Streams [file] once through SHA-256 and returns lowercase hex. */
    fun sha256Hex(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) digest.update(buffer, 0, read)
            }
        }
        return toHex(digest.digest())
    }

    /** SHA-256 of [bytes] as lowercase hex. */
    fun sha256Hex(bytes: ByteArray): String =
        toHex(MessageDigest.getInstance("SHA-256").digest(bytes))

    /** Lowercase hex encoding of [bytes]. */
    fun toHex(bytes: ByteArray): String =
        bytes.joinToString("") { byte -> "%02x".format(Locale.US, byte.toInt() and 0xFF) }

    /**
     * Evaluates the archive's signer certificates against [expectedSha256Hex].
     *
     * Exactly one signer is required; multiple signers, missing signatures, or
     * a digest mismatch all fail. [SignerEvaluation.detail] is a short machine
     * code (or null on a match).
     */
    fun evaluateSigner(
        multipleSigners: Boolean,
        certificates: List<ByteArray>,
        expectedSha256Hex: String,
    ): SignerEvaluation {
        if (multipleSigners || certificates.size > 1) {
            return SignerEvaluation(matches = false, detail = "multiple_signers")
        }
        if (certificates.isEmpty()) {
            return SignerEvaluation(matches = false, detail = "no_signatures")
        }
        val actual = sha256Hex(certificates[0])
        val expected = expectedSha256Hex.trim().lowercase(Locale.US)
        return if (actual == expected) {
            SignerEvaluation(matches = true, detail = null)
        } else {
            SignerEvaluation(matches = false, detail = "signer_mismatch")
        }
    }

    /** Result of evaluating the archive signer against the pinned fingerprint. */
    data class SignerEvaluation(val matches: Boolean, val detail: String?)

    /** Package name must match exactly (a null archive package never matches). */
    fun packageMatches(archivePackageName: String?, expectedPackage: String): Boolean =
        archivePackageName != null && archivePackageName == expectedPackage

    /**
     * Archive must carry the expected versionName and a strictly higher
     * versionCode than the installed app.
     */
    fun versionMatches(
        archiveVersionName: String?,
        expectedVersionName: String,
        archiveVersionCode: Long,
        installedVersionCode: Long,
    ): Boolean =
        archiveVersionName == expectedVersionName && archiveVersionCode > installedVersionCode

    /**
     * Picks the first failing machine code for [ApkVerificationResult.detail].
     * Returns "signer_check_unsupported" on API < 28 when other checks pass.
     */
    fun detailFor(
        hashMatches: Boolean,
        packageMatches: Boolean,
        versionMatches: Boolean,
        signerCheckSupported: Boolean,
        signerMatches: Boolean,
        signerDetail: String?,
    ): String? = when {
        !hashMatches -> "hash_mismatch"
        !packageMatches -> "package_mismatch"
        !versionMatches -> "version_mismatch"
        !signerCheckSupported -> "signer_check_unsupported"
        !signerMatches -> signerDetail ?: "signer_mismatch"
        else -> null
    }
}
