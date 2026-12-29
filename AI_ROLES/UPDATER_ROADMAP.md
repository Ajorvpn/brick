# UPDATER_ROADMAP.md — In-App Updater (Android, GitHub Releases)

> **Status:** Planning complete; implementation not started.
> **Feature branch:** `feat/in-app-updater` (all work happens here; `master` stays untouched until the final PR).
> **Scope:** Android direct-APK distribution via GitHub Releases only. No Google Play, no beta channel, no paid mirror/CDN.
> **Supersedes:** the earlier `docs/plans/in-app-updater.md` draft (removed; this file is the single source of truth).
> **Related:** `AI_ROLES/AGENTS.md`, `AI_ROLES/SECURITY.md` §8, `AI_ROLES/ARCHITECTURE.md` §3.5 (Pigeon-only channels) and §10.4 (P8-T4), `AI_ROLES/CODING_STANDARDS.md` §9, `AI_ROLES/DEFINITION_OF_DONE.md`.

---

## 0. Working agreement (branch & merge policy)

1. Every commit for this feature lands on `feat/in-app-updater`. Nothing is committed to `master` directly.
2. Commits are scoped per task ID below (e.g. `feat(updater): U1-T2 …`).
3. Task statuses follow `DEFINITION_OF_DONE.md` (`Not Started` → `In Progress` → `Ready for Human Review` → `Completed`). The agent never self-marks `Completed`.
4. This file is updated in the same commit as each task's status change; `AI_ROLES/PROJECT_STATE.md` and `AI_ROLES/ARCHITECTURE.md` are updated in U4-T2 (and whenever an approved architecture decision changes).
5. All code, comments, docs, commit messages in English; SPDX `GPL-3.0-or-later` header on every new source file; `very_good_analysis` clean; `dart format` clean.
6. Free-only constraint: no paid infrastructure, no paid CDN, no paid console fee is required for this feature.
7. Final delivery is one PR from `feat/in-app-updater` into `master`, CI green, human review before merge.

---

## 1. Human-approved product decisions (2026-12-29)

| Topic | Decision |
|---|---|
| Distribution channel | Direct APK from GitHub Releases only. No Play in-app updates. |
| Channel | **Stable only** (`vX.Y.Z`). No beta/prerelease channel. |
| Download trigger | **Never automatic.** In-app notification/banner; the user taps to download. |
| Notification surface | In-app banner + Settings row/badge. No system notification in v1. |
| Skip version | Yes — "Skip this version" hides that version until a newer one appears. |
| Auto check | On app open (post-frame), throttled to at most once per 24 h, non-blocking, single-flight; plus a manual "Check for updates" action in Settings. |
| Network | Download allowed on any network (Wi-Fi or mobile data). If VPN is disconnected, show a short non-blocking hint recommending VPN on for a more reliable download. |
| Install | Always user-confirmed through the Android system dialog. The user knows installing restarts the app and drops the VPN connection. |
| Update source | Static `update.json` manifest on the `updates` branch: `raw.githubusercontent.com` → `cdn.jsdelivr.net` → `github.com/.../releases/latest/download/update.json`. APK from GitHub Releases. No GitHub API, no mirror/CDN. |
| Google dependency | None for the feature. Android Developer Verification (2027) is an OS-level future constraint; per Google FAQ, checks do not run on devices physically located in comprehensively sanctioned countries (Iran), and Iran-based developers cannot complete verification. No console account is created now. |

---

## 2. Verified current-state facts (2026-12-29)

These were verified by reading the repo on `master` at `9262985`.

### App & toolchain
- Flutter 3.47.4 / Dart 3.13.3; `apps/mobile` package `mobile`, applicationId `dev.brickvpn.mobile`; `minSdk 24` (Android 7.0+), `compileSdk 37`, `targetSdk 36`; AGP 9.1.0, Kotlin 2.4.0; Pigeon 29.0.6 (manual codegen, generated files committed).
- `apps/mobile/pubspec.yaml`: `version: 0.4.2+5`. `path_provider` is already declared (`^2.1.2`, locked `2.1.6`); `crypto` (locked `3.0.7`, latest `3.0.8`) and `convert` (locked/latest `3.1.2`) are transitive and will become direct dependencies in U2-T2 (`crypto: ^3.0.8`, `convert: ^3.1.2` — both dart.dev, BSD-3).
- Local toolchain: Flutter at `~/.local/flutter` (Dart 3.13.3, not on default `PATH`), Android SDK at `~/Android/Sdk`, physical test device `RZ8M53WPMPF` (Samsung SM-A205F, Android 10 / API 29) connected via adb.

### Version display bug
- `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart:15` hardcodes `const String _appVersion = '0.4.0';` (used by the version tile and the license dialog).
- `apps/mobile/test/p11_t4_settings_screen_test.dart` asserts the literal `'0.4.0'`.
- No `package_info_plus` and no native version getter exist. Decision D4: read the real installed version through our own Pigeon plugin (no new third-party dependency).

### Release pipeline (`.github/workflows/release.yml`)
- Trigger: push of tags `v*`; `permissions: contents: write`.
- Builds split APKs (`app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`), universal `app-release.apk`, and `app-release.aab`; verifies APK signature against fingerprint `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b`; runs `scripts/generate_and_verify_checksums.sh` → `SHA256SUMS.txt`; publishes with `softprops/action-gh-release@v2` and `generate_release_notes: true`.
- Current release `v0.4.2` (2026-12-27) is marked **prerelease**, so `GET /repos/Ajorvpn/brick/releases/latest` returns 404. Asset sizes: arm64 78.2 MB, armv7 72.5 MB, x86_64 83.1 MB, universal 227.9 MB.
- No update manifest exists; no `updates` branch exists yet.
- Split-ABI `versionCode` offsets (Flutter docs, Flutter 3.47): `armeabi-v7a` = 1000 + build, `arm64-v8a` = 2000 + build, `x86_64` = 4000 + build (`x86` = 3000, not built); universal = build number (e.g. `0.4.2+5` arm64 = `2005`).

### Android manifest & security tests
- `apps/mobile/android/app/src/main/AndroidManifest.xml`: only `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` declared in the app module; `MainActivity` is a bare `FlutterActivity`; no `FileProvider`.
- `apps/mobile/test/supply_chain_and_manifest_security_test.dart`: permission allowlist (`INTERNET`, `ACCESS_NETWORK_STATE`, `BIND_VPN_SERVICE`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE`, `POST_NOTIFICATIONS`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`) and a prohibited list containing `android.permission.INSTALL_PACKAGES` (note: `REQUEST_INSTALL_PACKAGES` is a different, normal permission and does not contain that substring).
- `proguard_r8_hardening_test.dart` and `release_signing_security_test.dart` guard release configuration; the app proguard file keeps `dev.brickvpn.harness.**`.

### Existing patterns to reuse
- `packages/config_parser/lib/src/subscription/subscription_fetcher.dart`: HTTPS-only on every hop, ≤ 5 redirects, incremental byte cap, whole-fetch timeout, no exception text leaking hosts. **It buffers the whole body in memory, so it is not reused for the APK download.**
- `apps/mobile/lib/features/servers/...`: cache-first + mirror failover (`raw.githubusercontent.com` + `cdn.jsdelivr.net`), 30-min throttle, single-flight, `Result` (`Ok`/`Err` from `shared_utils`).
- `apps/mobile/lib/core/presentation/widgets/app_shell.dart:44`: `initState` post-frame trigger pattern (used for directory sync); startup stays network-free until then.
- `AppPreferencesRepository` has exactly two implementers: `SharedPreferencesAppPreferencesRepository` and `FakeAppPreferencesRepository` (same file).
- `AppFeedback` + `ErrorMapper` are the only allowed paths for transient error/success feedback (`CODING_STANDARDS.md` §5.1).
- `apps/mobile/test/localization_test_harness.dart` duplicates the English translation map; `localization_test.dart` asserts exact equality with `en.json`, and EN↔FA parity is asserted by `phase11_ui_ux_closeout_test.dart`.
- `AI_ROLES/ARCHITECTURE.md` §3.5: all platform channels must be Pigeon-generated; no hand-written MethodChannels.
- No update code exists anywhere; P8-T4 explicitly excluded in-app auto-update (`ROADMAP.md` P8-T4 Excluded).

### External facts verified (sources in §7)
- `PackageInstaller` is the supported install API; `ACTION_VIEW` + `FileProvider` is legacy.
- `REQUEST_INSTALL_PACKAGES` is a normal permission; the user grants "Install unknown apps" per app on Android 8+ (`canRequestPackageInstalls()` and `ACTION_MANAGE_UNKNOWN_APP_SOURCES` are API 26+).
- `SessionParams.setRequireUserAction(USER_ACTION_NOT_REQUIRED)` on API 31+ shows the system confirmation dialog immediately (Signal Android pattern); `UPDATE_PACKAGES_WITHOUT_USER_ACTION` must **not** be declared.
- `SessionParams.setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)` is API 33+ (informational signal to the system; safe to call only on API 33+).
- `PendingIntent` for the session status receiver needs `FLAG_MUTABLE | FLAG_UPDATE_CURRENT` on API 31+.
- `PackageManager.getPackageArchiveInfo` with `GET_SIGNING_CERTIFICATES` requires `GET_SIGNING_CERTIFICATES | GET_SIGNATURES` on Android 13 (known bug); on API 24–27 archive parsing only reads v1 (JAR) signatures and these APKs are v2/v3 only (`enableV1Signing = false`), so in-app signer pinning is API 28+ only.
- Pigeon 29.0.6 (same version as `vpn_engine_android`): `@async` host methods generate Kotlin `suspend fun` (since Pigeon 28.0.0) — do I/O inside `withContext(Dispatchers.IO)`. Latest Pigeon is 31.1.0; do not bump it in this feature.
- **Android 16 Advanced Protection Mode (AAPM)** blocks sideloading and blocks updates for apps originally installed from unknown sources; the install fails (`STATUS_FAILURE_BLOCKED`). Handle it as a distinct, localized error; do **not** add `QUERY_ADVANCED_PROTECTION_MODE` (least privilege).
- **Android 16 QPR2 (API 36.1)** adds `PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON`; installers with `REQUEST_INSTALL_PACKAGES` targeting ≤ API 36 may first receive `STATUS_PENDING_USER_ACTION`, then `STATUS_FAILURE_ABORTED` with the reason extra (and optionally `Intent.EXTRA_INTENT`). Handle both with clear messages.
- GitHub release assets redirect to `release-assets.githubusercontent.com`; single-range requests are supported but proxies may strip `Range`; no resume in v1.
- `https://github.com/<owner>/<repo>/releases/latest/download/<asset>` redirects to the latest non-prerelease, non-draft release asset (GitHub docs).
- Pushes made with the workflow's `GITHUB_TOKEN` do not create new workflow runs (GitHub docs) — pushing the `updates` branch cannot cause a CI loop.
- `softprops/action-gh-release` latest is v3.1.1 (2026-12-25); the repo pins `@v2`. Keep `@v2` in this feature (no unrelated action bump; a separate approved task can bump it).
- jsDelivr caches GitHub branch refs for up to 12 hours (fallback source only). `raw.githubusercontent.com` may cache for ~5 minutes.

---

## 3. Technical specification

### 3.1 `update.json` manifest (schema v1)

Generated by the release workflow, attached to the GitHub Release, and pushed to the orphan branch `updates`.

```json
{
  "schema": 1,
  "channel": "stable",
  "version": "0.4.3",
  "build": 6,
  "tag": "v0.4.3",
  "published_at": "2026-12-30T12:00:00Z",
  "notes": "- Change one\n- Change two",
  "assets": {
    "arm64-v8a":   { "url": "https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-arm64-v8a-release.apk",   "size": 82000000, "sha256": "…64 hex…" },
    "armeabi-v7a": { "url": "https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-armeabi-v7a-release.apk", "size": 76000000, "sha256": "…" },
    "x86_64":      { "url": "https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-x86_64-release.apk",      "size": 87000000, "sha256": "…" },
    "universal":   { "url": "https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-release.apk",             "size": 239000000, "sha256": "…" }
  }
}
```

Manifest fetch order (each attempt: HTTPS-only, ≤ 3 redirects, 10 s timeout, ≤ 64 KiB body cap, status 200):

1. `https://raw.githubusercontent.com/Ajorvpn/brick/updates/update.json`
2. `https://cdn.jsdelivr.net/gh/Ajorvpn/brick@updates/update.json`
3. `https://github.com/Ajorvpn/brick/releases/latest/download/update.json`

Parser rules (pure Dart, no I/O):
- Reject unknown `schema` (anything except `1`), reject `channel != "stable"`.
- `version` must match `^\d+\.\d+\.\d+$`; `build` non-negative int; `tag` must equal `v$version`; `published_at` valid UTC ISO-8601.
- `assets`: require at least `arm64-v8a` and `universal`; every URL must be `https`, host `github.com`, path starting `/Ajorvpn/brick/releases/download/`, no query/fragment/userinfo; `sha256` exactly 64 lowercase hex; `size` int in `(0, 400 MiB]`.
- Unknown extra keys are ignored; `notes` is plain text, length-capped (e.g. 8 KiB) before display.
- `min_supported_version` / forced update is intentionally **not** part of v1 (no speculative fields).

### 3.2 Version comparison

- Compare installed `versionName` (semver `X.Y.Z`) with manifest `version` using a small pure-Dart `compareSemver` (no new dependency).
- Update is offered only when `manifest.version > installed versionName`. Same or lower → "up to date".
- Never compare split-ABI `versionCode`s. The system installer independently rejects downgrades.
- Release workflow enforces `tag == "v" + pubspec version` (without `+build`).

### 3.3 Native plugin `packages/app_updater_android`

Layout mirrors `packages/vpn_engine_android`: `lib/` (barrel + `src/`), `pigeons/updater_api.dart`, `android/src/main/kotlin/dev/brickvpn/updater/`, `android/src/main/AndroidManifest.xml`, `android/build.gradle.kts`, `test/` (Dart) and Kotlin JVM tests. Added to the root `pubspec.yaml` workspace list; Flutter package so it is discovered by `melos run test:flutter` automatically (not added to `test:dart` scope / `test:flutter` ignore).

Pigeon draft (dartPackageName `app_updater_android`, Kotlin package `dev.brickvpn.updater`):

```dart
class AppVersionInfo { String versionName; int versionCode; }
class ApkVerificationResult {
  bool hashMatches;
  bool packageMatches;
  bool versionMatches;
  bool signerMatches; // false on API < 28 (unavailable) — separate `signerCheckSupported`
  bool signerCheckSupported;
  String? detail;     // short machine code, never a path or URL
}

@HostApi()
abstract class AppUpdaterHostApi {
  AppVersionInfo getAppVersion();
  List<String> getSupportedAbis();
  int getFreeStorageBytes();
  bool canRequestPackageInstalls();
  void openInstallPermissionSettings();
  @async
  ApkVerificationResult verifyApk(String path, String expectedSha256,
      String expectedPackage, String expectedVersionName);
  @async
  InstallResult installApk(String path); // returns when status receiver fires or launch fails
}
```

Kotlin rules:
- `@async` Pigeon methods are generated as Kotlin `suspend fun` (Pigeon 29); perform hashing, archive parsing, and session file copy inside `withContext(Dispatchers.IO)` — never on the main thread.
- `getAppVersion`: `PackageManager.getPackageInfo(packageName, 0)` → `versionName`, `longVersionCode`.
- `getFreeStorageBytes`: `StatFs(filesDir.absolutePath).availableBytes`.
- `canRequestPackageInstalls`: API 26+ `canRequestPackageInstalls()`, API 24–25 → `true` (global "Unknown sources" toggle; the installer handles refusal).
- `openInstallPermissionSettings`: `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` with `package:` URI (API 26+); API 24–25 → `Settings.ACTION_SECURITY_SETTINGS`; add `FLAG_ACTIVITY_NEW_TASK`.
- `verifyApk`: stream the file once → SHA-256 compare (case-insensitive) against `expectedSha256`; `getPackageArchiveInfo` with flags `GET_SIGNING_CERTIFICATES | GET_SIGNATURES` on API 28+ (fallback to `GET_SIGNATURES` only if `signingInfo == null`) / `GET_SIGNATURES` on 24–27; check `packageName`, `versionName`, and on API 28+ exactly one signer whose certificate SHA-256 equals the pinned constant `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b`; on API 24–27 report `signerCheckSupported = false`, `signerMatches = false` and let the Dart layer decide (OS enforces signer match on install).
- `installApk`: `PackageInstaller.SessionParams(MODE_FULL_INSTALL)` + `setAppPackageName(context.packageName)` + `setRequireUserAction(USER_ACTION_NOT_REQUIRED)` on API 31+ + `setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)` on API 33+; `createSession`, `openSession`, copy file bytes on `Dispatchers.IO`, `fsync`, `commit(pendingIntent.intentSender)`; `PendingIntent.getBroadcast(context, sessionId, Intent(context, UpdateInstallReceiver::class.java), FLAG_MUTABLE | FLAG_UPDATE_CURRENT)` (API 31+) / `FLAG_UPDATE_CURRENT` below. Never declare `UPDATE_PACKAGES_WITHOUT_USER_ACTION`.
- `UpdateInstallReceiver` (declared in the plugin manifest, `android:exported="false"`): on `STATUS_PENDING_USER_ACTION`, start `EXTRA_INTENT` with `FLAG_ACTIVITY_NEW_TASK` (and `EXTRA_NOT_UNKNOWN_SOURCE = true`); map `STATUS_SUCCESS`, `STATUS_FAILURE_*`, and specifically:
  - `STATUS_FAILURE_BLOCKED` → `blocked` (device policy, Play Protect/verifier, or Android 16 Advanced Protection Mode),
  - `STATUS_FAILURE_ABORTED` + `PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` (API 36.1+) → `developerVerificationFailed` (if an `EXTRA_INTENT` is present, expose it so the UI can let the OS explain),
  - other failures → `failed(statusCode)`; never log paths or exception strings that contain paths.
- Plugin manifest: only the receiver. App manifest adds `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />` only. No `FileProvider`, no `QUERY_ADVANCED_PROTECTION_MODE`.
- R8: add a keep rule for `dev.brickvpn.updater.**` (via plugin `consumerProguardFiles` or app proguard, matching the `vpn_engine_android` approach) and verify `proguard_r8_hardening_test.dart` still passes.

### 3.4 Update flow / state machine (Dart)

States (sealed): `idle`, `checking`, `upToDate`, `available(UpdateInfo)`, `downloading(UpdateInfo, progress)`, `verifying`, `readyToInstall(UpdateInfo, apkPath)`, `installing`, `awaitingPermission`, `failed(UpdateFailure)`.

- `check({force})`: throttle via `lastUpdateCheckAt` (24 h) unless `force`; single-flight; offline → silent no-op (auto) or explicit error (manual).
- `download()`: requires free space ≥ `asset.size + 32 MiB` headroom; streams to `<appSupport>/updates/brick-<version>-<abi>.apk.part`, renames on success; computes SHA-256 during streaming; on mismatch/size mismatch/network failure deletes the part file and transitions to `failed` with retry.
- `verify()` → calls native `verifyApk` (hash + package + version + signer on API 28+); any mismatch deletes the file and fails.
- `install()` → if `!canRequestPackageInstalls()` → `awaitingPermission` + open settings; on app resume re-check; then `installApk`; on `STATUS_SUCCESS` the app process is replaced by the system. Failures map to distinct user messages: `blocked` (device policy / Advanced Protection), `developerVerificationFailed` (API 36.1 reason extra), generic failure, or cancelled.
- `skip()` → stores `skippedUpdateVersion`; `later()` just closes UI.
- Cleanup: on startup and after install/failure remove files in `<appSupport>/updates/` that are not the current `readyToInstall` file; remove stale `.part` files.
- Downloaded file is kept only while `readyToInstall` (re-check on app start: if installed version already ≥ manifest version, delete it).

### 3.5 Security model

- Pinned signer certificate SHA-256: `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b` (const in app + native plugin; must match `docs/verifying-releases.md` and `release.yml`).
- Manifest and APK over HTTPS only, re-checked on every redirect hop, bounded hops, timeouts, byte caps; redirect hosts allowed: `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `raw.githubusercontent.com`, `cdn.jsdelivr.net`.
- No device identifiers, no telemetry, no query parameters added by the app; plain GET only; never log manifest/APK URLs (signed query strings), file paths, or exception strings that may embed them.
- Untrusted input: manifest body, APK bytes, native replies — all validated; parser is pure and bounded; APK path comes only from app-private storage.
- Storage: app-private support directory only (`path_provider` `getApplicationSupportDirectory()`), never external/shared storage.
- `AppPreferences` additions are `None`/`Low` sensitivity only: `brick.preferences.last_update_check_at` (int, UTC ms), `brick.preferences.skipped_update_version` (string).

### 3.6 Performance budget

- No network during `AppBootstrap.init`; auto check runs post-frame from `AppShell.initState` (same pattern as directory sync) and is fire-and-forget with a 10 s timeout.
- APK download is fully streaming (64 KiB chunks → `IOSink`, incremental `crypto` SHA-256); never buffer the APK in memory (78–228 MB). Progress events throttled to ≤ 4/s.
- Native `verifyApk` / `installApk` run off the main thread; Dart awaits a Pigeon async reply.
- No background service/WorkManager in v1: if the process dies mid-download, the `.part` file is deleted at next startup and the user retries.
- No resume in v1 (Range handling across proxies is unreliable; avoids append-corruption bugs).

### 3.7 UX (v1)

- **Settings → Diagnostics & About:** version tile shows real installed version (`versionName`), plus a new "Check for updates" row with state subtitle (checking / up to date / update available / downloading % / ready to install / error) and a badge when an update is available.
- **In-app banner** on Home (dismissible "Later") when an update is available; tap opens the update sheet.
- **Update sheet/dialog:** version + release notes + APK size + actions: **Download**, **Later**, **Skip this version**.
- **Downloading:** progress bar + percentage + Cancel.
- **Ready to install:** **Install** button; if unknown-sources permission missing → explain + button to open system settings, re-check on resume.
- **VPN hint:** if disconnected when the user starts a download, show a short inline note: "برای دانلود مطمئن‌تر توصیه می‌شود VPN روشن باشد" (non-blocking).
- **Errors:** via `AppFeedback.showError` + `ErrorMapper` (`HasUserMessage`); retry available.
- No system notification in v1; no forced update.

### 3.8 Localization

New keys under `updater.*` in both `apps/mobile/assets/translations/en.json` and `fa.json`, mirrored in `localization_test_harness.dart`. Planned keys: `updater.check_for_updates`, `updater.checking`, `updater.up_to_date`, `updater.update_available`, `updater.version_available`, `updater.download`, `updater.later`, `updater.skip_version`, `updater.downloading`, `updater.cancel`, `updater.verify_failed`, `updater.download_failed`, `updater.install`, `updater.ready_to_install`, `updater.permission_title`, `updater.permission_body`, `updater.open_settings`, `updater.vpn_hint`, `updater.install_failed`, `updater.install_blocked`, `updater.install_blocked_advanced_protection`, `updater.install_blocked_verification`, `updater.notes_title`, `updater.size_label`, `updater.retry`, `updater.open_release_page`.

### 3.9 Release pipeline changes

`.github/workflows/release.yml`:
1. Guard: tag matches `^v[0-9]+\.[0-9]+\.[0-9]+$`; equals `version:` in `apps/mobile/pubspec.yaml` before `+`.
2. Existing build / R8 check / signature verification / `SHA256SUMS.txt` steps unchanged.
3. New step: `dart run scripts/generate_update_manifest.dart --sums <SHA256SUMS.txt> --pubspec apps/mobile/pubspec.yaml --tag "$GITHUB_REF_NAME" --notes-file <notes> --published-at <utc> --base-url "https://github.com/Ajorvpn/brick/releases/download/$GITHUB_REF_NAME" --out update.json` (script has a `--self-test` mode used by CI).
4. Release step: `prerelease: false`, add `update.json` to `files`.
5. New step (after release succeeds): commit `update.json` to orphan branch `updates` and push with the workflow token (`contents: write` already set; no new secret; `ci.yml` does not run on `updates` pushes).
6. Notes source: `RELEASE_NOTES.md` at repo root if present, otherwise `git log --pretty='- %s' <previous-tag>..<tag>` (capped at 8 KiB).

### 3.10 Version display fix

- Add `appVersionProvider` (Pigeon `getAppVersion()`, injectable for tests) and replace `_appVersion` in `settings_screen.dart`; update `p11_t4_settings_screen_test.dart` to override the provider instead of asserting `0.4.0`.

---

## 4. Task breakdown

### Phase U0 — Release pipeline (no app code)

#### U0-T1 — Release tag/version guard and stable-only release

- **Status:** Not Started
- **Depends On:** —
- **Objective:** `release.yml` rejects tags that are not stable `vX.Y.Z` or do not match the app version, and publishes releases as non-prerelease.
- **Scope:** Included: `.github/workflows/release.yml`. Excluded: any Dart/Kotlin code, `ci.yml`.
- **Acceptance Criteria:**
  - [ ] A step fails fast when `GITHUB_REF_NAME` does not match `^v[0-9]+\.[0-9]+\.[0-9]+$` or its `X.Y.Z` differs from `apps/mobile/pubspec.yaml` `version:` (before `+`).
  - [ ] `softprops/action-gh-release@v2` gets `prerelease: false`.
  - [ ] Workflow remains valid YAML and all existing steps keep their behavior.
- **Notes for Agent:** Do not add secrets; `permissions: contents: write` already exists. Keep `v0.4.2` untouched.

#### U0-T2 — `update.json` generator script

- **Status:** Not Started
- **Depends On:** —
- **Objective:** A deterministic, dependency-free Dart CLI generates the schema-v1 manifest from `SHA256SUMS.txt`, pubspec, tag, notes, and publish time, with a self-test mode.
- **Scope:** Included: `scripts/generate_update_manifest.dart`, a CI check step in `.github/workflows/ci.yml` (self-test only). Excluded: app code, release publishing.
- **Acceptance Criteria:**
  - [ ] Produces the exact JSON shape in §3.1 with keys sorted deterministically and a trailing newline.
  - [ ] Reads SHA-256 and size for `app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`, `app-release.apk`; fails if any is missing.
  - [ ] `--self-test` runs in CI and covers: happy path, missing asset, bad hash, tag/pubspec mismatch, notes truncation.
  - [ ] No third-party dependencies (`dart:io`, `dart:convert` only); SPDX header present.
- **Notes for Agent:** Sizes come from the actual files (the sums file only has hashes and names). Never include absolute paths in output.

#### U0-T3 — Publish `update.json` with every release

- **Status:** Not Started
- **Depends On:** U0-T1, U0-T2
- **Objective:** Each stable release attaches `update.json` and publishes the same file to the `updates` branch, automatically and idempotently.
- **Scope:** Included: `.github/workflows/release.yml`. Excluded: app code; branch protection changes.
- **Acceptance Criteria:**
  - [ ] Release notes file is prepared (root `RELEASE_NOTES.md` if present, else `git log` since previous tag, ≤ 8 KiB).
  - [ ] `update.json` is generated and added to the release assets.
  - [ ] After release creation, `update.json` is committed to the orphan `updates` branch and pushed using the workflow token (first run creates the branch; later runs replace the file).
  - [ ] Re-running the workflow for the same tag does not fail on the branch push.
- **Notes for Agent:** Push `updates` with the checkout's persisted credentials; do not touch `master`. `ci.yml` only triggers on `master`/PR so no CI loop.

#### U0-T4 — Release/verification docs update

- **Status:** Not Started
- **Depends On:** U0-T3
- **Objective:** `docs/verifying-releases.md` documents the manifest URL(s) and the `updates` branch; this file's statuses are updated.
- **Scope:** Included: `docs/verifying-releases.md`, `AI_ROLES/UPDATER_ROADMAP.md`. Excluded: other docs (U4-T2).
- **Acceptance Criteria:**
  - [ ] Documents the three manifest URLs and how the app verifies hash + signature.
  - [ ] `AI_ROLES/UPDATER_ROADMAP.md` statuses reflect completed U0 tasks.

### Phase U1 — Native plugin `packages/app_updater_android`

#### U1-T1 — Plugin scaffold, Pigeon schema, generated code

- **Status:** Not Started
- **Depends On:** —
- **Objective:** A new Flutter Android platform plugin package exists with a committed Pigeon API, workspace wiring, and a minimal compiling Kotlin plugin class.
- **Scope:** Included: `packages/app_updater_android/**`, root `pubspec.yaml` workspace list. Excluded: `apps/mobile/**`.
- **Acceptance Criteria:**
  - [ ] Package follows `vpn_engine_android` conventions (`resolution: workspace`, AGP 9.1.0 config, `compileSdk 36`, `minSdk 24`, pigeon 29.0.6 dev dep, manual codegen command documented in `pigeons/updater_api.dart`).
  - [ ] Pigeon schema covers §3.3; generated `.g.dart`/`.g.kt` committed.
  - [ ] Dart barrel exposes the typed API; `flutter analyze` clean; Dart tests for the wrapper exist (fake host API).
- **Notes for Agent:** Pigeon codegen command: `cd packages/app_updater_android && dart run pigeon` (run with Flutter's Dart on `PATH`). Do not hand-write MethodChannel names.

#### U1-T2 — Kotlin implementation: version, ABI, storage, permission, verification, install

- **Status:** Not Started
- **Depends On:** U1-T1
- **Objective:** The plugin implements every Pigeon method per §3.3, including the `PackageInstaller` flow and signer pinning.
- **Scope:** Included: `packages/app_updater_android/android/**`, `apps/mobile/android/app/src/main/AndroidManifest.xml` (`REQUEST_INSTALL_PACKAGES` only), `apps/mobile/android/app/proguard-rules.pro` (keep rule if needed), `apps/mobile/test/supply_chain_and_manifest_security_test.dart` (allowlist update). Excluded: UI/Dart feature code; `vpn_engine_android`.
- **Acceptance Criteria:**
  - [ ] All Pigeon methods implemented; `@async` methods are Kotlin `suspend fun` and run hashing/archive parsing/session copy inside `withContext(Dispatchers.IO)`.
  - [ ] `verifyApk` returns structured flags; on API 28+ a mismatching signer certificate fails verification; on API 24–27 reports `signerCheckSupported = false`.
  - [ ] `installApk` uses `PackageInstaller` with `setAppPackageName`, `USER_ACTION_NOT_REQUIRED` on API 31+, `setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)` on API 33+, `FLAG_MUTABLE | FLAG_UPDATE_CURRENT` PendingIntent on API 31+, manifest receiver `exported="false"`, and handles `STATUS_PENDING_USER_ACTION` by launching `EXTRA_INTENT`.
  - [ ] Receiver maps `STATUS_FAILURE_BLOCKED` → `blocked` and `STATUS_FAILURE_ABORTED` + `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` → `developerVerificationFailed`; exposes `EXTRA_INTENT` when present.
  - [ ] `UPDATE_PACKAGES_WITHOUT_USER_ACTION` and `QUERY_ADVANCED_PROTECTION_MODE` are not declared; no `FileProvider` added.
  - [ ] Manifest security test updated deliberately (allowlist adds `REQUEST_INSTALL_PACKAGES`; `INSTALL_PACKAGES` stays prohibited); all existing security tests pass.
  - [ ] `cd apps/mobile && flutter build apk --debug` succeeds; release proguard/R8 test passes.
  - [ ] Kotlin JVM unit tests cover pure logic that does not need a device (e.g. receiver status-code mapping, version/semver helpers).
- **Notes for Agent:** Follow the Signal Android `ApkUpdateInstaller` pattern for the session; never log file paths. Test on device `RZ8M53WPMPF` (API 29) in U4-T1.

### Phase U2 — Dart domain/data (`apps/mobile/lib/features/updater/`)

#### U2-T1 — Domain models, manifest parser, semver compare, ABI selection

- **Status:** Not Started
- **Depends On:** —
- **Objective:** Pure-Dart, framework-free models and rules for update manifests, version comparison, and ABI selection.
- **Scope:** Included: `apps/mobile/lib/features/updater/domain/**`, tests under `apps/mobile/test/updater/`. Excluded: presentation, native, I/O.
- **Acceptance Criteria:**
  - [ ] `UpdateManifest`, `UpdateAsset`, `UpdateInfo` entities; parser implements §3.1 rules (rejects bad schema/channel/host/URL/hash/size; ignores unknown keys; caps notes).
  - [ ] `compareSemver` handles major/minor/patch ordering; malformed strings return a typed failure.
  - [ ] `selectAsset(abis, assets)` picks the first supported ABI, maps `armeabi` → `armeabi-v7a`, falls back to `universal`.
  - [ ] No Flutter imports in `domain/`; tests cover happy paths and hostile inputs.
- **Notes for Agent:** Use `shared_utils` `Result`/`Ok`/`Err`; no `dynamic` casts; SPDX headers.

#### U2-T2 — Hardened manifest fetcher + streaming APK downloader

- **Status:** Not Started
- **Depends On:** U2-T1
- **Objective:** Network layer that fetches the manifest from the three sources with failover and downloads the APK to app-private storage with progress and incremental SHA-256.
- **Scope:** Included: `apps/mobile/lib/features/updater/data/**`, `apps/mobile/pubspec.yaml` (`crypto: ^3.0.8` and `convert: ^3.1.2` direct deps; both dart.dev, BSD-3), tests. Excluded: UI; native plugin.
- **Acceptance Criteria:**
  - [ ] Manifest fetcher tries the three URLs in order, HTTPS-only on every hop, redirect cap, 10 s timeout, 64 KiB body cap, 200-only; returns typed failure; never throws; never logs URLs.
  - [ ] Downloader streams 64 KiB chunks to `<appSupport>/updates/<name>.part`, computes SHA-256 incrementally with `sha256.startChunkedConversion` + `AccumulatorSink<Digest>`, enforces size cap and free-space precheck (`getFreeStorageBytes` ≥ size + 32 MiB), reports throttled progress (≤ 4/s), renames to final path only on success, deletes `.part` on cancel/error.
  - [ ] Download URL validation: https, host `github.com`, path prefix `/Ajorvpn/brick/releases/download/`, no query/fragment.
  - [ ] Unit tests use fake transport + temp directories; cover failover, timeout, size cap, hash mismatch, cancellation, redirect downgrade rejection.
- **Notes for Agent:** Do not reuse `SubscriptionFetcher` for the APK (it buffers in memory). Use `path_provider` `getApplicationSupportDirectory()`.

#### U2-T3 — Preferences: last check time + skipped version

- **Status:** Not Started
- **Depends On:** —
- **Objective:** Persist `lastUpdateCheckAt` and `skippedUpdateVersion` in the existing non-secret preferences repository.
- **Scope:** Included: `apps/mobile/lib/core/data/repositories/app_preferences_repository.dart` (interface + SharedPreferences + Fake), `apps/mobile/test/app_preferences_repository_test.dart`. Excluded: other repositories.
- **Acceptance Criteria:**
  - [ ] New getters/setters on the interface, both implementations, and Fake; keys match §3.5.
  - [ ] Existing preference tests pass; new round-trip/default tests added.
- **Notes for Agent:** Only `None`/`Low` sensitivity data — see the security boundary comment at the top of the file.

#### U2-T4 — Update controller / state machine

- **Status:** Not Started
- **Depends On:** U2-T1, U2-T2, U2-T3, U1-T1
- **Objective:** Riverpod controller implementing §3.4 with throttling, single-flight, skip, download/verify/install orchestration and cleanup.
- **Scope:** Included: `apps/mobile/lib/features/updater/presentation/providers/**`, domain use cases if needed, tests. Excluded: widgets/screens.
- **Acceptance Criteria:**
  - [ ] `check({force})`: throttled 24 h via `lastUpdateCheckAt`, single-flight, offline no-op for auto check; `force` bypasses throttle.
  - [ ] Download → verify → ready → install transitions match §3.4; `skip` persists version and suppresses it until a newer version exists; `later` only dismisses UI.
  - [ ] Startup cleanup removes stale `.part` files and downloaded APKs that are not needed anymore.
  - [ ] All failures map to typed `UpdateFailure` implementing `HasUserMessage` or registered in `ErrorMapper`.
  - [ ] Tests with fakes cover state transitions, throttle, skip, double-tap/single-flight, failure paths.
- **Notes for Agent:** No business logic in widgets; providers via `@riverpod` codegen (manual `dart run build_runner build`).

### Phase U3 — UI, version display, localization

#### U3-T1 — Real installed version provider + Settings fix

- **Status:** Not Started
- **Depends On:** U1-T1
- **Objective:** Replace the hardcoded `_appVersion` with the real installed version from the native plugin.
- **Scope:** Included: `apps/mobile/lib/core/providers/app_version_provider.dart` (or under `features/updater`), `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart`, `apps/mobile/test/p11_t4_settings_screen_test.dart`. Excluded: other screens.
- **Acceptance Criteria:**
  - [ ] `_appVersion` constant removed; version tile and license dialog show the provider value.
  - [ ] Provider defaults safely in tests (override) and never crashes if the channel is unavailable.
  - [ ] Updated settings test passes without asserting `0.4.0`.

#### U3-T2 — Updater UI (Settings row, banner, sheet, progress, install flow)

- **Status:** Not Started
- **Depends On:** U2-T4, U3-T1
- **Objective:** Implement the UX in §3.7 with the existing design system (`ui_theme` glass cards, icons, spacing) and `AppFeedback`/`ErrorMapper`.
- **Scope:** Included: `apps/mobile/lib/features/updater/presentation/screens/**`, `widgets/**`, `apps/mobile/lib/core/presentation/widgets/app_shell.dart` (post-frame auto check), `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart` (row), `apps/mobile/lib/features/connection/presentation/screens/home_screen.dart` (banner). Excluded: native plugin, domain/data.
- **Acceptance Criteria:**
  - [ ] Settings row shows all states and a badge when available; manual check triggers `check(force: true)`.
  - [ ] Banner appears on Home only when an update is available and not skipped; "Later" dismisses for the session.
  - [ ] Sheet shows version, notes, size; actions Download / Later / Skip; downloading shows progress + Cancel; ready shows Install.
  - [ ] Permission flow opens system settings and re-checks on app resume (`WidgetsBindingObserver`); install failure maps to localized message.
  - [ ] VPN hint shown when disconnected at download start (non-blocking).
  - [ ] Auto check is post-frame, throttled, never blocks first frame; no network during bootstrap.
  - [ ] Widget tests cover each UI state, permission flow, and banner visibility.

#### U3-T3 — Localization EN/FA + harness

- **Status:** Not Started
- **Depends On:** U3-T2
- **Objective:** All new strings exist in `en.json`, `fa.json`, and `localization_test_harness.dart` with exact parity.
- **Scope:** Included: `apps/mobile/assets/translations/en.json`, `fa.json`, `apps/mobile/test/localization_test_harness.dart`. Excluded: code.
- **Acceptance Criteria:**
  - [ ] All `updater.*` keys in §3.8 present in both locales; Persian translations are natural and RTL-safe.
  - [ ] `localization_test.dart` and `phase11_ui_ux_closeout_test.dart` pass.

### Phase U4 — Verification, docs, merge

#### U4-T1 — Physical device E2E and release-build check

- **Status:** Not Started
- **Depends On:** U3-T2, U3-T3, U1-T2
- **Objective:** Prove the full update path on the physical device and a release build.
- **Scope:** Included: device testing, any bug fixes needed. Excluded: new features.
- **Acceptance Criteria:**
  - [ ] On `RZ8M53WPMPF`: install an older build, publish a newer stable test release (or point a local manifest at a test build), check → banner → download → verify → permission prompt → system installer → app restarts with the new version.
  - [ ] Failure cases verified: hash mismatch rejected, wrong signer rejected (API 28+), unknown-sources denied then granted, offline/blocked manifest error, downgrade rejected.
  - [ ] `flutter build apk --release` passes and the release build performs the same flow (Invariant 26).
  - [ ] Evidence (commands, log lines, screenshots) recorded in the task report; no secrets/paths leaked.

#### U4-T2 — Docs, full validation, PR to `master`

- **Status:** Not Started
- **Depends On:** U4-T1, U0-T4
- **Objective:** All repo docs updated and the feature branch is ready for review as one PR.
- **Scope:** Included: `AI_ROLES/ROADMAP.md` (link/section for the updater tasks), `AI_ROLES/PROJECT_STATE.md`, `AI_ROLES/ARCHITECTURE.md` (new updater architecture section), this file, PR description. Excluded: unrelated docs.
- **Acceptance Criteria:**
  - [ ] `melos run format --no-select`, `melos run analyze --no-select`, `melos run test --no-select` all pass (with `~/.local/flutter/bin` on `PATH`).
  - [ ] Docs updated; `master` history untouched; branch pushed.
  - [ ] PR opened from `feat/in-app-updater` to `master` with the DEFINITION_OF_DONE final report; human review requested.

---

## 5. Pre-flight checklist (before U0-T1)

- [ ] `export PATH="$HOME/.local/flutter/bin:$PATH"`; `flutter --version` matches 3.47.4 / Dart 3.13.3.
- [ ] Branch `feat/in-app-updater` is checked out and clean; `master` untouched.
- [ ] `adb devices` shows `RZ8M53WPMPF` (for U4-T1; not needed for U0–U3).
- [ ] Baseline `melos bootstrap` + `melos run analyze --no-select` run once before editing.
- [ ] Confirm `updates` branch does not exist yet (`git ls-remote origin updates`).
- [ ] Next version decided: `0.4.3+6` (first clean stable release after the feature merges).

---

## 6. Verification matrix

| Layer | What | Where |
|---|---|---|
| Pure unit | semver, manifest parse (hostile inputs), ABI selection, URL validation, hash mismatch, downloader caps/timeouts/cancel | `apps/mobile/test/updater/` |
| Plugin Dart | Pigeon wrapper against fake host API | `packages/app_updater_android/test/` |
| Kotlin JVM | status mapping / pure helpers | `packages/app_updater_android/android/src/test/` |
| Widget | Settings row states, banner, sheet, progress, permission flow, localization | `apps/mobile/test/updater/` + updated `p11_t4_settings_screen_test.dart` |
| Release | `release.yml` guard + manifest generation + `updates` push | CI dry-run / manual tag on branch |
| Device | full update flow + failure paths | SM-A205F (`RZ8M53WPMPF`) |
| Regression | existing security/manifest/proguard/localization tests | `melos run test --no-select` |

---

## 7. Risks, limits, and deferred work

- **Android Developer Verification (2027):** OS-level; per Google FAQ, checks do not run on devices physically in comprehensively sanctioned countries (Iran) and Iran-based developers cannot complete verification. No console account in v1; revisit if distribution to non-Iran regions matters. API 36.1 installs can return `STATUS_FAILURE_ABORTED` + `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON`; surfaced as a dedicated message.
- **Android 16 Advanced Protection Mode (AAPM):** if a user enables AAPM, sideloaded apps (including self-updates of apps originally installed from unknown sources) are blocked by the OS. v1 detects `STATUS_FAILURE_BLOCKED` and shows a dedicated message; it does not request `QUERY_ADVANCED_PROTECTION_MODE`.
- **GitHub availability in Iran:** release assets redirect to `release-assets.githubusercontent.com`, which may be blocked or slow. v1 shows a clear error, Retry, and an "open release page" fallback (browser) plus the VPN hint; no paid mirror.
- **jsDelivr branch cache:** up to 12 h; fallback only (raw is primary, may cache ~5 min).
- **No resume in v1:** partial `.part` is deleted on failure/startup; user retries. Revisit later with single-range + `If-Range` if needed.
- **API 24–27:** no in-app signer pinning (v2/v3-only APKs); OS installer still enforces signer match; hash/package/version checks still run.
- **No system notification / no forced update / no beta channel** in v1 (explicit human decisions; can be added later without schema breakage via `schema` bump).
- **Desktop/iOS updaters** are out of scope (see `ROADMAP.md` P12-T6 for Windows).

---

## 8. Merge and release checklist

1. All U0–U4 tasks `Ready for Human Review`; CI green on `feat/in-app-updater`.
2. Human reviews and merges the PR into `master` (no direct commits to `master` before this).
3. After merge: bump version if needed (`0.4.3+6`), tag `v0.4.3`, push the tag → `release.yml` builds, verifies, publishes the stable release + `update.json` + `updates` branch.
4. Verify the three manifest URLs resolve and the app on an older build offers `0.4.3`.
5. Tag `v0.4.4` (or next) to verify a real in-app update end to end.

---

## 9. Sources verified (2026-12-29)

Re-checked against current official documentation before starting U0:

- **Android `PackageInstaller` / `SessionParams` / status extras** — developer.android.com/reference/android/content/pm/PackageInstaller and `.../PackageInstaller.SessionParams` (`USER_ACTION_NOT_REQUIRED`, `setRequireUserAction` conditions, `setPackageSource` API 33+, `STATUS_*`, `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` API 36.1).
- **`canRequestPackageInstalls()` (API 26+) and `ACTION_MANAGE_UNKNOWN_APP_SOURCES`** — Android Developers Blog "Making it safer to get apps on Android O" (2017-08-22) and PackageManager reference.
- **PackageManager archive signing APIs** — `GET_SIGNING_CERTIFICATES` (API 28+) / `GET_SIGNATURES` (deprecated), `SigningInfo.getApkContentsSigners()`, Issue Tracker 243324820 (Android 13 `getPackageArchiveInfo` needs both flags).
- **Signal Android `ApkUpdateInstaller.kt` / `ApkUpdatePackageInstallerReceiver.kt`** (main branch) — reference pattern for `PackageInstaller` session, `USER_ACTION_NOT_REQUIRED` on API 31+, `FLAG_MUTABLE | FLAG_UPDATE_CURRENT`, `STATUS_PENDING_USER_ACTION` → `EXTRA_INTENT`.
- **Android 16 Advanced Protection Mode** — developer.android.com/privacy-and-security/advanced-protection-mode and support.google.com/android/answer/16339980 ("block the installation of apps from unknown sources and block updates for apps originally installed from unknown sources").
- **Android Developer Verification** — developer.android.com/developer-verification, FAQ (`guides/faq`: sanctioned-country exemption; limited → full migration statement), blog post "Expanding Android developer verification in 2027" (2026-11-19: global rollout begins January 2027, gradual expansion to all installation sources), Android Developer Console help pages (limited distribution restrictions, plan changes).
- **Pigeon** — flutter/packages pigeon README and pub.dev changelog (28.0.0: `@async` generates Kotlin `suspend`; 29.0.6 pinned in repo; latest 31.1.0).
- **Flutter split-per-ABI version codes** — docs.flutter.dev/deployment/android (`ABI_VERSION * 1000 + versionCode`; ABI offsets 1/2/4 for armeabi-v7a/arm64-v8a/x86_64) and Flutter Gradle plugin release notes (2026-12-07).
- **Dart packages** — pub.dev/packages/crypto (3.0.8, dart.dev, BSD-3) and pub.dev/packages/convert (3.1.2, dart.dev, BSD-3); `path_provider` already declared in `apps/mobile/pubspec.yaml` (`^2.1.2`, locked 2.1.6).
- **GitHub** — docs.github.com "Linking to releases" (`/releases/latest/download/<asset>`), "GITHUB_TOKEN" concept ("events triggered by the GITHUB_TOKEN will not create a new workflow run"), GitHub API release-asset redirect notes (`release-assets.githubusercontent.com`, single-range 206, multi-range rejected).
- **jsDelivr** — jsdelivr.com/documentation (GitHub branch refs cached 12 hours).
- **Action versions** — `softprops/action-gh-release` latest v3.1.1 (2026-12-25); repo pins `@v2` (kept intentionally in this feature).

No new paid service, account, or dependency outside dart.dev/flutter.dev packages is required by this plan.
