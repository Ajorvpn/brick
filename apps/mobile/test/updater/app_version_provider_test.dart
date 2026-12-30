// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:app_updater_android/app_updater_android.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/presentation/providers/app_version_provider.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';

import 'update_controller_test_support.dart';

void main() {
  test('reads and trims the installed version from native', () async {
    final host = FakeAppUpdaterHostApi()
      ..version = AppVersionInfo(versionName: ' 2.3.4 ', versionCode: 42);
    final container = ProviderContainer(
      overrides: [
        appUpdaterProvider.overrideWithValue(AppUpdater(hostApi: host)),
      ],
    );
    addTearDown(container.dispose);

    expect(await container.read(appVersionProvider.future), equals('2.3.4'));
  });

  test('falls back when native version name is empty', () async {
    final host = FakeAppUpdaterHostApi()
      ..version = AppVersionInfo(versionName: '   ', versionCode: 42);
    final container = ProviderContainer(
      overrides: [
        appUpdaterProvider.overrideWithValue(AppUpdater(hostApi: host)),
      ],
    );
    addTearDown(container.dispose);

    expect(
      await container.read(appVersionProvider.future),
      equals(kUnknownAppVersion),
    );
  });

  test('falls back when native version call fails', () async {
    final host = FakeAppUpdaterHostApi()
      ..versionError = StateError('channel unavailable');
    final container = ProviderContainer(
      overrides: [
        appUpdaterProvider.overrideWithValue(AppUpdater(hostApi: host)),
      ],
    );
    addTearDown(container.dispose);

    expect(
      await container.read(appVersionProvider.future),
      equals(kUnknownAppVersion),
    );
  });
}
