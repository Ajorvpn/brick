// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * U1-T2 implementation of [AppUpdaterHostApi].
 *
 * Hashing, archive parsing, and PackageInstaller session copying run on
 * [Dispatchers.IO], never on the main thread. No method logs or returns file
 * paths, URLs, or exception strings; `detail` and `reasonCode` are short
 * machine codes only.
 */
class AppUpdaterHostApiImpl(
    private val appContext: Context,
) : AppUpdaterHostApi {

    override fun getAppVersion(): AppVersionInfo {
        val info = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
        val versionName = info.versionName ?: ""
        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        return AppVersionInfo(versionName, versionCode)
    }

    override fun getSupportedAbis(): List<String> = Build.SUPPORTED_ABIS.toList()

    override fun getFreeStorageBytes(): Long =
        StatFs(appContext.filesDir.absolutePath).availableBytes

    override fun canRequestPackageInstalls(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            appContext.packageManager.canRequestPackageInstalls()
        } else {
            true
        }

    override fun openInstallPermissionSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${appContext.packageName}"),
            )
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            appContext.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            val fallback = Intent(Settings.ACTION_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            appContext.startActivity(fallback)
        }
    }

    override suspend fun verifyApk(
        path: String,
        expectedSha256: String,
        expectedPackage: String,
        expectedVersionName: String,
    ): ApkVerificationResult = withContext(Dispatchers.IO) {
        val signerCheckSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
        val file = File(path)
        if (!file.isFile || !file.canRead()) {
            return@withContext ApkVerificationResult(
                hashMatches = false,
                packageMatches = false,
                versionMatches = false,
                signerMatches = false,
                signerCheckSupported = signerCheckSupported,
                archiveParsed = false,
                detail = "file_unreadable",
            )
        }
        val expectedHash = expectedSha256.trim().lowercase(Locale.US)
        val hashMatches = runCatching { ApkVerificationLogic.sha256Hex(file) == expectedHash }
            .getOrDefault(false)

        val archive = runCatching {
            appContext.packageManager.getPackageArchiveInfo(path, archiveFlags(signerCheckSupported))
        }.getOrNull()
        if (archive == null) {
            return@withContext ApkVerificationResult(
                hashMatches = false,
                packageMatches = false,
                versionMatches = false,
                signerMatches = false,
                signerCheckSupported = signerCheckSupported,
                archiveParsed = false,
                detail = "parse_failed",
            )
        }

        val packageMatches = ApkVerificationLogic.packageMatches(
            archive.packageName,
            expectedPackage,
        )
        val versionMatches = ApkVerificationLogic.versionMatches(
            archiveVersionName = archive.versionName,
            expectedVersionName = expectedVersionName,
            archiveVersionCode = archiveVersionCode(archive),
            installedVersionCode = getAppVersion().versionCode,
        )
        var signerMatches = false
        var signerDetail: String? = null
        if (signerCheckSupported) {
            val evaluation = runCatching { evaluateArchiveSigner(archive) }
                .getOrElse {
                    ApkVerificationLogic.SignerEvaluation(
                        matches = false,
                        detail = "signer_mismatch",
                    )
                }
            signerMatches = evaluation.matches
            signerDetail = evaluation.detail
        }
        val detail = ApkVerificationLogic.detailFor(
            hashMatches = hashMatches,
            packageMatches = packageMatches,
            versionMatches = versionMatches,
            signerCheckSupported = signerCheckSupported,
            signerMatches = signerMatches,
            signerDetail = signerDetail,
        )
        ApkVerificationResult(
            hashMatches = hashMatches,
            packageMatches = packageMatches,
            versionMatches = versionMatches,
            signerMatches = signerMatches,
            signerCheckSupported = signerCheckSupported,
            archiveParsed = true,
            detail = detail,
        )
    }

    override suspend fun installApk(path: String): InstallResult = withContext(Dispatchers.IO) {
        val file = File(path)
        if (!file.isFile || !file.canRead() || file.length() <= 0L) {
            return@withContext InstallResult(InstallOutcome.FAILED, 0, null)
        }
        if (!canRequestPackageInstalls()) {
            return@withContext InstallResult(InstallOutcome.FAILED, 0, null)
        }
        val installer = appContext.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(appContext.packageName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                setPackageSource(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
            }
        }
        val sessionId = try {
            installer.createSession(params)
        } catch (_: Exception) {
            return@withContext InstallResult(InstallOutcome.FAILED, 0, null)
        }
        val pending = InstallSessionRegistry.register(sessionId)
        if (pending == null) {
            runCatching { installer.abandonSession(sessionId) }
            return@withContext InstallResult(InstallOutcome.FAILED, 0, null)
        }
        var committed = false
        try {
            installer.openSession(sessionId).use { session ->
                session.openWrite("base.apk", 0, file.length()).use { output ->
                    FileInputStream(file).use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            if (read > 0) output.write(buffer, 0, read)
                        }
                        output.flush()
                    }
                    session.fsync(output)
                }
                val intent = Intent(appContext, UpdateInstallReceiver::class.java)
                    .setPackage(appContext.packageName)
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
                val pendingIntent = PendingIntent.getBroadcast(appContext, sessionId, intent, flags)
                session.commit(pendingIntent.intentSender)
                committed = true
            }
        } catch (_: Exception) {
            if (!committed) {
                runCatching { installer.abandonSession(sessionId) }
                InstallSessionRegistry.clear(sessionId)
                return@withContext InstallResult(InstallOutcome.FAILED, 0, null)
            }
        }
        val first = pending.first.await()
        if (first.outcome != InstallOutcome.PENDING_USER_ACTION) {
            InstallSessionRegistry.clear(sessionId)
        }
        first
    }

    override suspend fun awaitInstallResult(): InstallResult {
        val pending = InstallSessionRegistry.active()
            ?: return InstallResult(InstallOutcome.FAILED, 0, null)
        val result = pending.final.await()
        InstallSessionRegistry.clear(pending.sessionId)
        return result
    }

    @Suppress("DEPRECATION")
    private fun archiveFlags(signerCheckSupported: Boolean): Int =
        if (signerCheckSupported) {
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else {
            PackageManager.GET_SIGNATURES
        }

    private fun archiveVersionCode(archive: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archive.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            archive.versionCode.toLong()
        }

    private fun evaluateArchiveSigner(archive: PackageInfo): ApkVerificationLogic.SignerEvaluation {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = archive.signingInfo
            if (signingInfo != null) {
                if (signingInfo.hasMultipleSigners()) {
                    return ApkVerificationLogic.evaluateSigner(
                        multipleSigners = true,
                        certificates = emptyList(),
                        expectedSha256Hex = PINNED_SIGNER_SHA256,
                    )
                }
                val signers = signingInfo.apkContentsSigners
                val certificates = signers?.map { it.toByteArray() } ?: emptyList()
                return ApkVerificationLogic.evaluateSigner(
                    multipleSigners = false,
                    certificates = certificates,
                    expectedSha256Hex = PINNED_SIGNER_SHA256,
                )
            }
        }
        @Suppress("DEPRECATION")
        val signatures = archive.signatures
        val certificates = signatures?.map { it.toByteArray() } ?: emptyList()
        return ApkVerificationLogic.evaluateSigner(
            multipleSigners = certificates.size > 1,
            certificates = certificates,
            expectedSha256Hex = PINNED_SIGNER_SHA256,
        )
    }

    companion object {
        /** Production release signing certificate SHA-256 (lowercase hex). */
        const val PINNED_SIGNER_SHA256 =
            "563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b"
    }
}
