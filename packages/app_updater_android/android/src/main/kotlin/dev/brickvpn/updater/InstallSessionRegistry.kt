// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import kotlinx.coroutines.CompletableDeferred

/**
 * One in-flight install session, correlated by [sessionId].
 *
 * [first] resolves with the first status broadcast (usually
 * `pendingUserAction`); [final] resolves with the final status broadcast.
 */
internal class PendingInstall(val sessionId: Int) {
    val first = CompletableDeferred<InstallResult>()
    val final = CompletableDeferred<InstallResult>()
}

/**
 * Process-wide registry correlating a PackageInstaller session with status
 * broadcasts delivered to [UpdateInstallReceiver].
 *
 * The receiver is instantiated by the system and has no reference to the
 * plugin instance, so the correlation state must be process-wide. It is
 * in-memory only: if the process dies while the system dialog is open, Dart
 * startup reconciliation rebuilds state from disk (UPDATER_ROADMAP §3.4).
 */
internal object InstallSessionRegistry {
    private val lock = Any()
    private var active: PendingInstall? = null

    /** Registers [sessionId] as the single active install, or null if busy. */
    fun register(sessionId: Int): PendingInstall? {
        synchronized(lock) {
            if (active != null) return null
            return PendingInstall(sessionId).also { active = it }
        }
    }

    /** Returns the active pending install, if any. */
    fun active(): PendingInstall? = synchronized(lock) { active }

    /** Clears [sessionId] if it is the active install. */
    fun clear(sessionId: Int) {
        synchronized(lock) {
            if (active?.sessionId == sessionId) active = null
        }
    }

    /** Clears the active session (plugin detach and unit tests). */
    fun reset() {
        synchronized(lock) { active = null }
    }

    /**
     * Handles a status broadcast from PackageInstaller.
     *
     * On `STATUS_PENDING_USER_ACTION` launches the system confirmation dialog
     * immediately (the user is in the app) and completes [PendingInstall.first].
     * On a final status completes both deferreds; unknown sessions are ignored.
     */
    fun onBroadcast(context: Context, intent: Intent) {
        val statusCode = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val reasonCode = if (
            intent.hasExtra(PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON)
        ) {
            intent.getIntExtra(
                PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON,
                0,
            )
        } else {
            null
        }
        val result = InstallStatusMapper.map(statusCode, reasonCode)
        val pending = synchronized(lock) {
            active?.takeIf { it.sessionId == sessionId || sessionId == -1 }
        } ?: return

        if (statusCode == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            val userAction = parcelableIntent(intent, Intent.EXTRA_INTENT)
            val launched = userAction != null && runCatching {
                userAction.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                userAction.putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
                context.startActivity(userAction)
            }.isSuccess
            if (!launched) {
                val failed = InstallResult(InstallOutcome.FAILED, statusCode.toLong(), null)
                pending.first.complete(failed)
                pending.final.complete(failed)
                return
            }
            pending.first.complete(result)
            return
        }

        if (result.outcome == InstallOutcome.DEVELOPER_VERIFICATION_FAILED) {
            val explanation = parcelableIntent(intent, Intent.EXTRA_INTENT)
            if (explanation != null) {
                runCatching {
                    explanation.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(explanation)
                }
            }
        }
        pending.first.complete(result)
        pending.final.complete(result)
    }

    @Suppress("DEPRECATION")
    private fun parcelableIntent(intent: Intent, key: String): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Intent::class.java)
        } else {
            intent.getParcelableExtra(key) as? Intent
        }
}
