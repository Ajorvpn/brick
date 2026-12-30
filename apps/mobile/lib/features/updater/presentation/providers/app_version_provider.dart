// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'app_version_provider.g.dart';

/// Fallback version shown when native version information is unavailable.
const String kUnknownAppVersion = '0.0.0';

/// Reads the installed application version name from Android's PackageManager.
///
/// Never throws: when the platform channel is unavailable (for example in
/// widget tests or on unsupported platforms) it resolves to
/// [kUnknownAppVersion] so the Settings screen always renders safely.
@Riverpod(keepAlive: true)
Future<String> appVersion(Ref ref) async {
  try {
    final info = await ref.watch(appUpdaterProvider).getAppVersion();
    final name = info.versionName.trim();
    return name.isEmpty ? kUnknownAppVersion : name;
  } on Object {
    return kUnknownAppVersion;
  }
}
