// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.content.pm.PackageInstaller

/**
 * Pure mapping from PackageInstaller status broadcasts to [InstallResult].
 *
 * [statusCode] is `PackageInstaller.EXTRA_STATUS`; [reasonCode] is the
 * optional `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` value (API 36.1+).
 * Only short machine codes are produced — never paths or exception strings.
 */
internal object InstallStatusMapper {
    fun map(statusCode: Int, reasonCode: Int? = null): InstallResult = when (statusCode) {
        PackageInstaller.STATUS_SUCCESS ->
            InstallResult(InstallOutcome.SUCCESS, statusCode.toLong(), null)
        PackageInstaller.STATUS_PENDING_USER_ACTION ->
            InstallResult(InstallOutcome.PENDING_USER_ACTION, statusCode.toLong(), null)
        PackageInstaller.STATUS_FAILURE_BLOCKED ->
            InstallResult(InstallOutcome.BLOCKED, statusCode.toLong(), null)
        PackageInstaller.STATUS_FAILURE_ABORTED ->
            if (reasonCode != null) {
                InstallResult(
                    InstallOutcome.DEVELOPER_VERIFICATION_FAILED,
                    statusCode.toLong(),
                    reasonCode.toString(),
                )
            } else {
                InstallResult(InstallOutcome.CANCELLED, statusCode.toLong(), null)
            }
        else -> InstallResult(InstallOutcome.FAILED, statusCode.toLong(), null)
    }
}
