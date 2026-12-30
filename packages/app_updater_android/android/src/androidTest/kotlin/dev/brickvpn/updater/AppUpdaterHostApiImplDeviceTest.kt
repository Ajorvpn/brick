// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.content.Context
import android.os.Build
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Before
import org.junit.Test

/**
 * On-device checks for [AppUpdaterHostApiImpl] using real Android
 * PackageManager / archive parsing paths.
 *
 * The test APK verifies itself: its package/version match and its hash can be
 * checked, while its debug signature must not match the production pin and
 * its version code is not strictly greater than the installed one. No
 * PackageInstaller session is created by these tests.
 */
class AppUpdaterHostApiImplDeviceTest {
    private lateinit var context: Context
    private lateinit var impl: AppUpdaterHostApiImpl

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        impl = AppUpdaterHostApiImpl(context)
    }

    private fun sha256Hex(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }

    private fun selfApk(): File {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return File(info.applicationInfo!!.sourceDir)
    }

    @Test
    fun getAppVersion_matchesInstalledPackage() {
        val info = impl.getAppVersion()
        val pkg = context.packageManager.getPackageInfo(context.packageName, 0)
        assertEquals(pkg.versionName ?: "", info.versionName)
        assertTrue(info.versionCode >= 0L)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            assertEquals(pkg.longVersionCode, info.versionCode)
        }
    }

    @Test
    fun getSupportedAbis_returnsDeviceAbis() {
        val abis = impl.getSupportedAbis()
        assertTrue(abis.isNotEmpty())
        assertTrue(abis.contains("arm64-v8a") || abis.contains("armeabi-v7a"))
    }

    @Test
    fun getFreeStorageBytes_isPositive() {
        assertTrue(impl.getFreeStorageBytes() > 0L)
    }

    @Test
    fun canRequestPackageInstalls_returnsWithoutThrowing() {
        val result = impl.canRequestPackageInstalls()
        assertTrue(result || !result)
    }

    @Test
    fun installApk_withoutInstallPermission_failsFastWithoutSession() = runTest {
        assumeFalse(
            "Install-unknown-apps permission is already granted on this device",
            impl.canRequestPackageInstalls(),
        )
        val result = impl.installApk(selfApk().absolutePath)
        assertEquals(InstallOutcome.FAILED, result.outcome)
        assertEquals(0L, result.statusCode)
        val finalResult = impl.awaitInstallResult()
        assertEquals(InstallOutcome.FAILED, finalResult.outcome)
        assertEquals(0L, finalResult.statusCode)
    }

    @Test
    fun verifyApk_selfApk_hashesAndPackageMatchButVersionIsNotNewer() = runTest {
        val apk = selfApk()
        assertTrue(apk.isFile)
        val version = impl.getAppVersion()
        val result = impl.verifyApk(
            path = apk.absolutePath,
            expectedSha256 = sha256Hex(apk).uppercase(),
            expectedPackage = context.packageName,
            expectedVersionName = version.versionName,
        )
        assertTrue(result.archiveParsed)
        assertTrue(result.hashMatches)
        assertTrue(result.packageMatches)
        assertFalse("installed version is not strictly newer than itself", result.versionMatches)
        assertEquals("version_mismatch", result.detail)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            assertTrue(result.signerCheckSupported)
            assertFalse("debug-signed test APK must not match production pin", result.signerMatches)
        } else {
            assertFalse(result.signerCheckSupported)
            assertFalse(result.signerMatches)
        }
    }

    @Test
    fun verifyApk_wrongHash_reportsHashMismatch() = runTest {
        val apk = selfApk()
        val version = impl.getAppVersion()
        val result = impl.verifyApk(
            path = apk.absolutePath,
            expectedSha256 = "0".repeat(64),
            expectedPackage = context.packageName,
            expectedVersionName = version.versionName,
        )
        assertTrue(result.archiveParsed)
        assertFalse(result.hashMatches)
        assertTrue(result.packageMatches)
        assertEquals("hash_mismatch", result.detail)
    }

    @Test
    fun verifyApk_wrongPackage_reportsPackageMismatch() = runTest {
        val apk = selfApk()
        val version = impl.getAppVersion()
        val result = impl.verifyApk(
            path = apk.absolutePath,
            expectedSha256 = sha256Hex(apk),
            expectedPackage = "com.example.not.brickvpn",
            expectedVersionName = version.versionName,
        )
        assertTrue(result.archiveParsed)
        assertTrue(result.hashMatches)
        assertFalse(result.packageMatches)
        assertEquals("package_mismatch", result.detail)
    }

    @Test
    fun verifyApk_nonApkFile_isParseFailureWithAllMatchesFalse() = runTest {
        val file = File(context.cacheDir, "not-an-apk.bin")
        file.writeText("this is not an apk")
        try {
            val result = impl.verifyApk(
                path = file.absolutePath,
                expectedSha256 = sha256Hex(file),
                expectedPackage = context.packageName,
                expectedVersionName = "0.0.1",
            )
            assertFalse(result.archiveParsed)
            assertFalse(result.hashMatches)
            assertFalse(result.packageMatches)
            assertFalse(result.versionMatches)
            assertFalse(result.signerMatches)
            assertEquals("parse_failed", result.detail)
        } finally {
            file.delete()
        }
    }

    @Test
    fun verifyApk_missingFile_reportsFileUnreadable() = runTest {
        val result = impl.verifyApk(
            path = File(context.cacheDir, "does-not-exist.apk").absolutePath,
            expectedSha256 = "a".repeat(64),
            expectedPackage = context.packageName,
            expectedVersionName = "0.0.1",
        )
        assertFalse(result.archiveParsed)
        assertFalse(result.hashMatches)
        assertFalse(result.packageMatches)
        assertFalse(result.versionMatches)
        assertFalse(result.signerMatches)
        assertEquals("file_unreadable", result.detail)
    }

    @Test
    fun installApk_missingOrEmptyFile_failsWithoutCreatingSession() = runTest {
        val missing = impl.installApk(File(context.cacheDir, "missing.apk").absolutePath)
        assertEquals(InstallOutcome.FAILED, missing.outcome)
        assertEquals(0L, missing.statusCode)

        val empty = File(context.cacheDir, "empty.apk").apply { writeBytes(ByteArray(0)) }
        try {
            val emptyResult = impl.installApk(empty.absolutePath)
            assertEquals(InstallOutcome.FAILED, emptyResult.outcome)
            assertEquals(0L, emptyResult.statusCode)
        } finally {
            empty.delete()
        }
    }

    @Test
    fun awaitInstallResult_withNoActiveSession_returnsFailed() = runTest {
        val result = impl.awaitInstallResult()
        assertEquals(InstallOutcome.FAILED, result.outcome)
        assertEquals(0L, result.statusCode)
    }
}
