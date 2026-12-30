// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Receives PackageInstaller status broadcasts for the session created by
 * [AppUpdaterHostApiImpl.installApk].
 *
 * Declared in the plugin manifest with `android:exported="false"` and reached
 * through an explicit PendingIntent component. Never logs paths or exception
 * strings.
 */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        InstallSessionRegistry.onBroadcast(context.applicationContext, intent)
    }
}
