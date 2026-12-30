// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * Flutter plugin entry point for the Brick VPN Android in-app updater.
 *
 * Registers [AppUpdaterHostApiImpl] on the Pigeon-generated [AppUpdaterHostApi]
 * channels and clears the handler on detach.
 */
class AppUpdaterAndroidPlugin : FlutterPlugin {
    internal var impl: AppUpdaterHostApiImpl? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val host = AppUpdaterHostApiImpl(binding.applicationContext)
        impl = host
        AppUpdaterHostApi.setUp(binding.binaryMessenger, host)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        AppUpdaterHostApi.setUp(binding.binaryMessenger, null)
        InstallSessionRegistry.reset()
        impl = null
    }
}
