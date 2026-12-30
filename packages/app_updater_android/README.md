# app_updater_android — Android in-app updater plugin (Phase U1)

Flutter Android platform plugin for Brick VPN's in-app updater. It exposes a
Pigeon-generated, type-safe API (U1-T1) and its Kotlin implementation (U1-T2):
installed version/ABI reporting, free-storage and install-permission checks,
APK verification against the pinned production signer certificate, and the
user-confirmed `PackageInstaller` install flow.

## Layout

| Path | Purpose |
|---|---|
| `pigeons/updater_api.dart` | Pigeon schema (source of truth for the bridge) |
| `lib/src/updater_api.g.dart` | Generated Dart bridge (committed; do not edit) |
| `android/src/main/kotlin/dev/brickvpn/updater/UpdaterApi.g.kt` | Generated Kotlin bridge (committed; do not edit) |
| `lib/src/app_updater.dart` | Injectable `AppUpdater` wrapper used by the app |
| `android/src/main/kotlin/dev/brickvpn/updater/` | Kotlin plugin implementation |
| `test/` | Dart wrapper tests with a fake host API |

## Code generation (manual)

```sh
cd packages/app_updater_android
dart run pigeon --input pigeons/updater_api.dart
dart format lib/src/updater_api.g.dart
```

Pigeon is pinned to `29.0.6`. Generated files are committed so every bridge
change is reviewable in the diff.

## Android module

The Android module is a standalone Gradle project (same AGP 9.1.0 recipe as
`vpn_engine_android`), with `compileSdk = 37` and `minSdk = 24`.

```sh
cd packages/app_updater_android/android
./gradlew testDebugUnitTest          # 20 host-JVM tests
./gradlew connectedDebugAndroidTest  # 12 device tests (API 24+ device)
```

The instrumentation test manifest mirrors the consuming app's
`REQUEST_INSTALL_PACKAGES` permission so `canRequestPackageInstalls()` can be
exercised on device; the plugin manifest itself declares no permissions.

For a standalone build, create `android/local.properties` with
`sdk.dir=/path/to/Android/Sdk` (gitignored).

## Security invariants

- `verifyApk` hashes the file in a streaming pass and checks package name,
  version name, a strictly higher version code, and (API 28+) a single signer
  whose certificate SHA-256 equals the pinned production fingerprint.
- `installApk` checks `canRequestPackageInstalls()` before creating a session
  and fails fast with `failed`/status 0 if the permission is absent (on API 29
  the system's blocked-permission dialog does not send a final broadcast when
  cancelled). It always uses `USER_ACTION_REQUIRED` on API 31+; it never
  requests silent installs and never declares
  `UPDATE_PACKAGES_WITHOUT_USER_ACTION`.
- No file paths, URLs, or exception strings are logged or returned to Dart;
  `detail` and `reasonCode` are short machine codes only.
