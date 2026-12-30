// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import java.io.File
import java.security.MessageDigest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ApkVerificationLogicTest {
    @get:Rule
    val temp = TemporaryFolder()

    private fun digestHex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(bytes)
            .joinToString("") { "%02x".format(it.toInt() and 0xFF) }

    @Test
    fun `sha256Hex streams a file and matches MessageDigest`() {
        val bytes = ByteArray(200_000) { (it % 251).toByte() }
        val file: File = temp.newFile("sample.apk").apply { writeBytes(bytes) }
        assertEquals(digestHex(bytes), ApkVerificationLogic.sha256Hex(file))
    }

    @Test
    fun `evaluateSigner accepts exactly one certificate matching the pin`() {
        val cert = "certificate-bytes".toByteArray()
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = false,
            certificates = listOf(cert),
            expectedSha256Hex = ApkVerificationLogic.sha256Hex(cert),
        )
        assertTrue(evaluation.matches)
        assertNull(evaluation.detail)
    }

    @Test
    fun `evaluateSigner ignores expected hex case and whitespace`() {
        val cert = "another-cert".toByteArray()
        val upper = "  " + ApkVerificationLogic.sha256Hex(cert).uppercase() + "\n"
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = false,
            certificates = listOf(cert),
            expectedSha256Hex = upper,
        )
        assertTrue(evaluation.matches)
    }

    @Test
    fun `evaluateSigner rejects a mismatching certificate`() {
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = false,
            certificates = listOf("wrong-cert".toByteArray()),
            expectedSha256Hex = ApkVerificationLogic.sha256Hex("right-cert".toByteArray()),
        )
        assertFalse(evaluation.matches)
        assertEquals("signer_mismatch", evaluation.detail)
    }

    @Test
    fun `evaluateSigner rejects multiple signers`() {
        val cert = "cert".toByteArray()
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = true,
            certificates = listOf(cert),
            expectedSha256Hex = ApkVerificationLogic.sha256Hex(cert),
        )
        assertFalse(evaluation.matches)
        assertEquals("multiple_signers", evaluation.detail)
    }

    @Test
    fun `evaluateSigner rejects two certificates even without the flag`() {
        val cert = "cert".toByteArray()
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = false,
            certificates = listOf(cert, cert),
            expectedSha256Hex = ApkVerificationLogic.sha256Hex(cert),
        )
        assertFalse(evaluation.matches)
        assertEquals("multiple_signers", evaluation.detail)
    }

    @Test
    fun `evaluateSigner rejects missing signatures`() {
        val evaluation = ApkVerificationLogic.evaluateSigner(
            multipleSigners = false,
            certificates = emptyList(),
            expectedSha256Hex = "a".repeat(64),
        )
        assertFalse(evaluation.matches)
        assertEquals("no_signatures", evaluation.detail)
    }

    @Test
    fun `packageMatches requires exact non-null package`() {
        assertTrue(ApkVerificationLogic.packageMatches("dev.brickvpn.mobile", "dev.brickvpn.mobile"))
        assertFalse(ApkVerificationLogic.packageMatches("dev.brickvpn.mobile2", "dev.brickvpn.mobile"))
        assertFalse(ApkVerificationLogic.packageMatches(null, "dev.brickvpn.mobile"))
    }

    @Test
    fun `versionMatches requires expected version name and strictly higher code`() {
        assertTrue(ApkVerificationLogic.versionMatches("0.4.3", "0.4.3", 2006, 2005))
        assertFalse(ApkVerificationLogic.versionMatches("0.4.2", "0.4.3", 2006, 2005))
        assertFalse(ApkVerificationLogic.versionMatches("0.4.3", "0.4.3", 2005, 2005))
        assertFalse(ApkVerificationLogic.versionMatches("0.4.3", "0.4.3", 2004, 2005))
        assertFalse(ApkVerificationLogic.versionMatches(null, "0.4.3", 2006, 2005))
    }

    @Test
    fun `detailFor prioritizes hash then package then version then signer`() {
        assertEquals(
            "hash_mismatch",
            ApkVerificationLogic.detailFor(false, false, false, true, false, "signer_mismatch"),
        )
        assertEquals(
            "package_mismatch",
            ApkVerificationLogic.detailFor(true, false, false, true, false, "signer_mismatch"),
        )
        assertEquals(
            "version_mismatch",
            ApkVerificationLogic.detailFor(true, true, false, true, false, "signer_mismatch"),
        )
        assertEquals(
            "signer_mismatch",
            ApkVerificationLogic.detailFor(true, true, true, true, false, "signer_mismatch"),
        )
        assertNull(ApkVerificationLogic.detailFor(true, true, true, true, true, null))
    }

    @Test
    fun `detailFor reports signer check unsupported below API 28`() {
        assertEquals(
            "signer_check_unsupported",
            ApkVerificationLogic.detailFor(true, true, true, false, false, null),
        )
    }

    @Test
    fun `pinned signer constant matches the production certificate fingerprint`() {
        assertEquals(
            "563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b",
            AppUpdaterHostApiImpl.PINNED_SIGNER_SHA256,
        )
    }
}
