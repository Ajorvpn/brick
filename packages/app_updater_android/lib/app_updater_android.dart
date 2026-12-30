// SPDX-License-Identifier: GPL-3.0-or-later

/// Brick VPN's Android in-app updater platform plugin (Phase U1).
///
/// Exposes a typed, injectable `AppUpdater` client and the Pigeon-generated
/// `AppUpdaterHostApi` declared in `pigeons/updater_api.dart`. Regenerate the
/// bridge with:
///
/// ```sh
/// cd packages/app_updater_android
/// dart run pigeon --input pigeons/updater_api.dart
/// dart format lib/src/updater_api.g.dart
/// ```
///
/// The generated `.g.dart`/`.g.kt` files are committed and must not be
/// edited by hand.
library;

export 'src/app_updater.dart';
export 'src/updater_api.g.dart';
