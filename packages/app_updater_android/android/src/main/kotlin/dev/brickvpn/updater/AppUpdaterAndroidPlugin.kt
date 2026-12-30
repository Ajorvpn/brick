// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * Flutter plugin entry point for the Brick VPN Android in-app updater.
 *
 * U1-T1 registers the package and commits the Pigeon-generated API; U1-T2
 * attaches the real [AppUpdaterHostApi] implementation and the install
 * receiver wiring.
 */
class AppUpdaterAndroidPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // U1-T2 wires AppUpdaterHostApi.setUp(binding.binaryMessenger, impl).
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // U1-T2 clears the host API handler.
    }
}
