# UPDATER_ROADMAP.md — In-App Updater (Android, GitHub Releases)

> **Status:** Planning complete (revision 2, 2026-12-29 after multi-agent review); Phases U0 (release pipeline, audit, docs), U1 (native plugin), U2-T1–T4 (Dart domain, hardened data layer, preferences, update controller), and U3-T1–T3 (real installed version, updater UI, EN/FA localization) are `Ready for Human Review` (2026-12-30). U4-T1 is `Blocked` on human release/device-app prerequisites (adversarial suite and API 29 plugin/installer verification complete; full release-signed app E2E not run). U4-T2 is `Blocked` only on PR publication (docs and full melos validation complete; branch pushed; no GitHub write access from this device).
> **Feature branch:** `feat/in-app-updater` (all work happens here; `master` stays untouched until the final PR).
> **Scope:** Android direct-APK distribution via GitHub Releases only. No Google Play, no beta channel, no paid mirror/CDN.
> **Related:** `AI_ROLES/AGENTS.md`, `AI_ROLES/SECURITY.md` §8, `AI_ROLES/ARCHITECTURE.md` §3.5 (Pigeon-only channels) and §10.4 (P8-T4), `AI_ROLES/CODING_STANDARDS.md` §9, `AI_ROLES/DEFINITION_OF_DONE.md`.

---

## 0. Working agreement (branch, git, and merge policy)

1. Every change for this feature lands on `feat/in-app-updater`. Nothing is committed to `master` directly.
2. **Git rule (from `PROJECT_STATE.md` lines 10–16):** AI coding agents are prohibited from running git write commands (`add`, `commit`, `push`, `branch`, tags) unless the human maintainer explicitly authorizes it for this feature. In this thread the maintainer explicitly authorized the agent to commit and push **only on `feat/in-app-updater`**; `master`, tags, and releases remain human-only.
3. `master` is merged into the branch (never rebased) whenever it moves: `git fetch origin master && git merge origin/master`. The branch was synced with `origin/master` (`d4154c7`) on 2026-12-29 (merge commit `1d02f66`).
4. Commits are scoped per task ID below (e.g. `feat(updater): U1-T2 …`).
5. Task statuses follow `DEFINITION_OF_DONE.md` (`Not Started` → `In Progress` → `Ready for Human Review` → `Completed`). The agent never self-marks `Completed`.
6. `AI_ROLES/PROJECT_STATE.md` is updated at the end of **every** task (not only at the end of the feature). `AI_ROLES/ROADMAP.md` is updated whenever a task changes state or an approved scope change lands (P8-T4 exclusion is amended in U0-T0).
7. All code, comments, docs, commit messages in English; SPDX `GPL-3.0-or-later` header on every new source file; `very_good_analysis` clean; `dart format` clean.
8. Free-only constraint: no paid infrastructure, no paid CDN, no paid console fee is required for this feature.
9. Final delivery is one PR from `feat/in-app-updater` into `master`, CI green, human review and human merge.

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
| Install | Always user-confirmed through the Android system dialog (`USER_ACTION_REQUIRED`). The user knows installing restarts the app and drops the VPN connection. |
| Update source | Static `update.json` manifest on the `updates` branch: `raw.githubusercontent.com` → `cdn.jsdelivr.net` → `github.com/.../releases/latest/download/update.json`. APK from GitHub Releases. No GitHub API, no mirror/CDN. |
| Google dependency | None for the feature. Android Developer Verification (2027) is an OS-level future constraint; per Google FAQ, checks do not run on devices physically located in comprehensively sanctioned countries (Iran), and Iran-based developers cannot complete verification. No console account is created now. Users outside Iran may need Android's "advanced flow" or ADB once enforcement reaches their region (see §7). |

---

## 2. Verified current-state facts (2026-12-29)

Verified by reading the repo on `feat/in-app-updater` after merging `origin/master` at `d4154c7`.

### App & toolchain
- Flutter 3.47.4 / Dart 3.13.3; `apps/mobile` package `mobile`, applicationId `dev.brickvpn.mobile`; `minSdk 24` (Android 7.0+), `compileSdk 37`, `targetSdk 36`; AGP 9.1.0, Kotlin 2.4.0; Pigeon 29.0.6 (manual codegen, generated files committed).
- `apps/mobile/pubspec.yaml`: `version: 0.4.2+5`. `path_provider` is already declared (`^2.1.2`, locked `2.1.6`); `crypto` (locked `3.0.7`, latest `3.0.8`) and `convert` (locked/latest `3.1.2`) are transitive and will become direct dependencies in U2-T2 (`crypto: ^3.0.8`, `convert: ^3.1.2` — both dart.dev, BSD-3).
- Local toolchain: Flutter at `~/.local/flutter` (Dart 3.13.3, not on default `PATH`), Android SDK at `~/Android/Sdk`, physical test device `RZ8M53WPMPF` (Samsung SM-A205F, Android 10 / API 29) connected via adb.
- **Production release keystore is not present on this machine** (`/home/bellard/.brickvpn-keystore/` does not exist; only `~/.android/debug.keystore` is available). The production key lives in GitHub Actions secrets + the maintainer's offline backups. Local release-signed builds are therefore not possible here unless the maintainer supplies the keystore; E2E must use CI-built artifacts (see U4-T1).
- Local `~/Projects/brick-vpn` has uncommitted working-tree changes; it is never touched by this feature.

### Version display & hardcoded-version audit (2026-12-29)
Full-repo scan for version-like literals and stale version claims. Each finding has an owning task; U0-T0 resolves everything except `_appVersion` (U3-T1) and sizes (U0-T4).

| # | Location | Finding | Owner |
|---|---|---|---|
| 1 | `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart:20` | `const String _appVersion = '0.4.0';` hardcoded (used at lines 318, 778, 1924: footer mark, license dialog, about sheet) while pubspec is `0.4.2+5` | U3-T1 |
| 2 | `apps/mobile/test/p11_t4_settings_screen_test.dart:134,244` | Asserts literal `'v0.4.0'` and `'0.4.0'` | U3-T1 |
| 3 | `packages/config_parser/lib/src/subscription/subscription_fetcher.dart:15` | `defaultSubscriptionUserAgent = 'BrickVPN/1.0'` — stale fake version sent to every subscription/feed host; tests assert it at `subscription_fetcher_test.dart:400,546` | U0-T0 |
| 4 | `README.md:8,42` | Claims "Current Status: Android MVP Release (v1.0.0)" and links v1.0.0 notes as current; actual latest release is `v0.4.2` | U0-T0 |
| 5 | `README.md:35-39`, `docs/verifying-releases.md:29-33` | Sizes stale: say ~47/42/51/132/108 MB; actual v0.4.2 assets are 78.2 / 72.5 / 83.1 / 227.9 / 169.4 MB | U0-T4 |
| 6 | `scripts/prepare_github_release_bundle.sh:25,118-139` | Hardcodes `docs/release/github-release-v1.0.0.md`, `versionName="1.0.0"`, `versionCode="2001"`, tag `v1.0.0` | U0-T0 |
| 7 | `docs/release-signing-and-key-recovery.md:60` | Says tag pushes are handled by `ci.yml` (now `release.yml`) with a `v1.0.0` example | U0-T4 |
| 8 | `docs/design/launch-loading-mockup.html:410` | Static mockup text `v0.4.0` | optional (leave as mockup or update in U0-T0) |
| 9 | `docs/release/github-release-v1.0.0.md`, `mvp-milestone-retrospective.md`, `play-store-submission-guide.md`, `docs/testing/manual-qa-protocol.md` | Historical v1.0.0 records. **Keep** (tests require them: `github_release_readiness_test.dart`, `phase10_mvp_milestone_closeout_test.dart`); README must stop presenting them as current while keeping the `docs/release/github-release-v1.0.0.md` link the test requires | U0-T0 |
| 10 | `packages/vpn_engine_android/.../PigeonVpnApiImpl.kt:426`, test comments | Historical comments mentioning v0.4.0 — acceptable as history | none |

Single source of truth is `apps/mobile/pubspec.yaml` `version: X.Y.Z+B`. Anything user-visible must come from the native `PackageManager` (versionName/versionCode) or be derived from pubspec at build/release time. `apps/mobile/android/app/build.gradle.kts` already uses `flutter.versionCode` / `flutter.versionName` (no hardcode there).

### Release pipeline (`.github/workflows/release.yml`)
- Trigger: push of tags `v*`; `permissions: contents: write`; `actions/checkout@v6` with default **shallow** fetch (no `fetch-depth`).
- Builds split APKs (`app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`), universal `app-release.apk`, and `app-release.aab`; verifies APK signature against fingerprint `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b`; runs `scripts/generate_and_verify_checksums.sh` → `SHA256SUMS.txt`; publishes with `softprops/action-gh-release@v2` and `generate_release_notes: true`.
- Current release `v0.4.2` (2026-12-27) is marked **prerelease**, so `GET /repos/Ajorvpn/brick/releases/latest` returns 404. Asset sizes: arm64 78.2 MB, armv7 72.5 MB, x86_64 83.1 MB, universal 227.9 MB, aab 169.4 MB.
- No update manifest exists; no `updates` branch exists yet; no `concurrency` group.
- Split-ABI `versionCode` offsets (Flutter docs, Flutter 3.47): `armeabi-v7a` = 1000 + build, `arm64-v8a` = 2000 + build, `x86_64` = 4000 + build (`x86` = 3000, not built); universal = build number (e.g. `0.4.2+5` arm64 = `2005`, universal = `5`).

### Android manifest & security tests
- `apps/mobile/android/app/src/main/AndroidManifest.xml`: only `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` declared in the app module; `MainActivity` is a bare `FlutterActivity`; no `FileProvider`.
- `apps/mobile/test/supply_chain_and_manifest_security_test.dart`: permission allowlist (`INTERNET`, `ACCESS_NETWORK_STATE`, `BIND_VPN_SERVICE`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE`, `POST_NOTIFICATIONS`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`) and a prohibited list containing `android.permission.INSTALL_PACKAGES` (note: `REQUEST_INSTALL_PACKAGES` is a different, normal permission and does not contain that substring).
- `proguard_r8_hardening_test.dart` asserts `vpn_engine_android` declares `consumerProguardFiles("proguard-rules.pro")` and keeps `dev.brickvpn.harness.**`; the app proguard file keeps `dev.brickvpn.harness.**`. A new plugin must follow the same consumer-proguard pattern.
- `github_release_readiness_test.dart` asserts README contains `docs/release/github-release-v1.0.0.md`, `docs/verifying-releases.md`, `docs/privacy-policy.md`, the releases URL, and `app-arm64-v8a-release.apk`; with `VERIFY_RELEASE_ARTIFACTS=true` it runs `scripts/prepare_github_release_bundle.sh`. `phase10_mvp_milestone_closeout_test.dart` asserts the Phase 10 docs/scripts exist.

### Existing patterns to reuse
- `packages/config_parser/lib/src/subscription/subscription_fetcher.dart`: HTTPS-only on every hop, ≤ 5 redirects, incremental byte cap, whole-fetch timeout, no exception text leaking hosts. **It buffers the whole body in memory, so it is not reused for the APK download.**
- `apps/mobile/lib/features/servers/...`: cache-first + mirror failover (`raw.githubusercontent.com` + `cdn.jsdelivr.net`), 30-min throttle, single-flight, `Result` (`Ok`/`Err` from `shared_utils`).
- `apps/mobile/lib/core/presentation/widgets/app_shell.dart`: `initState` post-frame trigger pattern (used for directory sync); startup stays network-free until then.
- `AppPreferencesRepository` has exactly two implementers: `SharedPreferencesAppPreferencesRepository` and `FakeAppPreferencesRepository` (same file).
- `AppFeedback` + `ErrorMapper` are the only allowed paths for transient error/success feedback (`CODING_STANDARDS.md` §5.1).
- `apps/mobile/test/localization_test_harness.dart` duplicates the English translation map; `localization_test.dart` asserts exact equality with `en.json`, and EN↔FA parity is asserted by `phase11_ui_ux_closeout_test.dart`.
- `AI_ROLES/ARCHITECTURE.md` §3.5: all platform channels must be Pigeon-generated; no hand-written MethodChannels.
- No update code exists anywhere; P8-T4 explicitly excluded in-app auto-update (`ROADMAP.md` P8-T4 Excluded). Amending that exclusion is recorded in `ROADMAP.md` by U0-T0.

### External facts verified (sources in §9)
- `PackageInstaller` is the supported install API; `ACTION_VIEW` + `FileProvider` is legacy.
- `REQUEST_INSTALL_PACKAGES` is a normal permission; the user grants "Install unknown apps" per app on Android 8+ (`canRequestPackageInstalls()` and `ACTION_MANAGE_UNKNOWN_APP_SOURCES` are API 26+).
- `SessionParams.setRequireUserAction`: on API 31+, `USER_ACTION_REQUIRED` guarantees `STATUS_PENDING_USER_ACTION` with `Intent.EXTRA_INTENT` (launch immediately if the user is actively using the app). A silent install requires **all** of: `USER_ACTION_NOT_REQUIRED`, a high target API, self-update, **and** declaring `UPDATE_PACKAGES_WITHOUT_USER_ACTION`. We declare none of that: use `USER_ACTION_REQUIRED` and never `UPDATE_PACKAGES_WITHOUT_USER_ACTION`.
- `SessionParams.setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)` is API 33+ (informational signal to the system; call only on API 33+).
- `PendingIntent` for the session status receiver needs `FLAG_MUTABLE | FLAG_UPDATE_CURRENT` on API 31+, and the intent must be **explicit** (a concrete receiver class) — required for mutable PendingIntents on Android 14+.
- `PackageManager.getPackageArchiveInfo` with `GET_SIGNING_CERTIFICATES` requires `GET_SIGNING_CERTIFICATES or GET_SIGNATURES` on API 33+ (known Android 13 bug where `signingInfo` is null); on API 28–32 `GET_SIGNING_CERTIFICATES` works. On API 24–27 archive parsing only reads v1 (JAR) signatures and these APKs are v2/v3 only (`enableV1Signing = false`), so in-app signer pinning is API 28+ only. A `null` archive `PackageInfo` is always a verification failure.
- Pigeon 29.0.6 (same version as `vpn_engine_android`): `@async` host methods generate Kotlin `suspend fun` (since Pigeon 28.0.0) — do I/O inside `withContext(Dispatchers.IO)`. Pigeon maps Dart `int` to Kotlin `Long` (use `longVersionCode`). Latest Pigeon is 31.1.0; do not bump it in this feature.
- **Android 16 Advanced Protection Mode (AAPM)** blocks sideloading and blocks updates for apps originally installed from unknown sources; the install fails (`STATUS_FAILURE_BLOCKED`). Handle it as a distinct, localized error; do **not** add `QUERY_ADVANCED_PROTECTION_MODE` (least privilege).
- **Android 16 QPR2 (API 36.1)** adds `PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON`; installers with `REQUEST_INSTALL_PACKAGES` targeting ≤ API 36 may first receive `STATUS_PENDING_USER_ACTION`, then `STATUS_FAILURE_ABORTED` with the reason extra (and optionally `Intent.EXTRA_INTENT`). Handle both with clear messages.
- GitHub release assets redirect to `release-assets.githubusercontent.com`; single-range requests are supported but proxies may strip `Range`; no resume in v1.
- `https://github.com/<owner>/<repo>/releases/latest/download/<asset>` redirects to the latest non-prerelease, non-draft release asset (GitHub docs) — the asset filename must be identical across releases (`update.json`).
- Pushes made with the workflow's `GITHUB_TOKEN` do not create new workflow runs (GitHub docs) — pushing the `updates` branch cannot cause a CI loop.
- `softprops/action-gh-release` latest is v3.1.1 (2026-12-25); the repo pins `@v2`. Keep `@v2` in this feature (no unrelated action bump; a separate approved task can bump it).
- jsDelivr caches GitHub branch refs for up to 12 hours (fallback only; a manual purge is available via jsDelivr's purge tool if a hotfix ever needs it). `raw.githubusercontent.com` may cache for ~5 minutes.

---

## 3. Technical specification

### 3.1 `update.json` manifest (schema v1)

Generated by the release workflow, attached to the GitHub Release, and pushed to the orphan branch `updates`. The filename is **always exactly `update.json`**.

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

1. `https://raw.githubusercontent.com/<repo>/updates/update.json`
2. `https://cdn.jsdelivr.net/gh/<repo>@updates/update.json`
3. `https://github.com/<repo>/releases/latest/download/update.json`

`<repo>` is a compile-time constant `BRICK_UPDATER_REPO` (default `Ajorvpn/brick`), overridable only at build time via `--dart-define=BRICK_UPDATER_REPO=Ajorvpn/brick-updater-test` for E2E testing (same pattern as `BRICK_SUB_URLS`). It is never runtime-configurable.

Parser rules (pure Dart, no I/O):
- Reject unknown `schema` (anything except `1`), reject `channel != "stable"`.
- `version` must match `^\d+\.\d+\.\d+$`; `build` non-negative int; `tag` must equal `v$version`; `published_at` valid UTC ISO-8601.
- `assets`: **all four** keys (`arm64-v8a`, `armeabi-v7a`, `x86_64`, `universal`) are required; every URL must be `https`, host `github.com`, path starting `/Ajorvpn/brick/releases/download/` (or `/<BRICK_UPDATER_REPO>/releases/download/`), no query/fragment/userinfo; `sha256` exactly 64 lowercase hex; `size` int in `(0, 400 MiB]`.
- Unknown extra keys are ignored; `notes` is plain text, length-capped (e.g. 8 KiB) before display.
- `min_supported_version` / forced update is intentionally **not** part of v1 (no speculative fields).

### 3.2 Version & ABI selection rules

- Compare installed `versionName` (semver `X.Y.Z`) with manifest `version` using a small pure-Dart `compareSemver` (no new dependency). Update is offered only when `manifest.version > installed versionName`.
- **ABI rule (fixes the universal downgrade trap):**
  - The device ABI comes from `Build.SUPPORTED_ABIS`; map `armeabi` → `armeabi-v7a`.
  - Installed `versionCode` offset = `installedVersionCode ~/ 1000` (0 = universal install, 1 = armeabi-v7a, 2 = arm64-v8a, 4 = x86_64).
  - If the installed build is a split install (offset > 0): the update asset MUST be the matching split for the device ABI (same offset). **Never fall back to `universal`** — its `versionCode` (base build, e.g. `6`) is lower than the installed split (`2006`) and Android rejects it as a downgrade.
  - If the installed build is universal (offset == 0): the `universal` asset is allowed (and is the only asset that can upgrade it safely).
  - If the device ABI has no matching asset (e.g. 32-bit x86): report `unsupportedDevice` — no download, no universal fallback.
  - Expected new `versionCode` for the chosen asset = `offset * 1000 + build`; reject if `<= installedVersionCode` before download/install.
- Never compare raw `versionCode`s across different ABIs. The system installer independently rejects downgrades.
- Release workflow enforces `tag == "v" + pubspec version` (without `+build`).

### 3.3 Native plugin `packages/app_updater_android`

Layout mirrors `packages/vpn_engine_android`: `lib/` (barrel + `src/`), `pigeons/updater_api.dart`, `android/src/main/kotlin/dev/brickvpn/updater/`, `android/src/main/AndroidManifest.xml`, `android/build.gradle.kts`, `test/` (Dart) and Kotlin JVM tests. Added to the root `pubspec.yaml` workspace list; Flutter package so it is discovered by `melos run test:flutter` automatically (not added to `test:dart` scope / `test:flutter` ignore).
Build config matches the app: **`compileSdk = 37`**, `minSdk = 24`, AGP 9.1.0, Kotlin 2.4.0, `consumerProguardFiles("proguard-rules.pro")`.

Pigeon draft (dartPackageName `app_updater_android`, Kotlin package `dev.brickvpn.updater`):

```dart
class AppVersionInfo { String versionName; int versionCode; } // int -> Kotlin Long

class ApkVerificationResult {
  bool hashMatches;
  bool packageMatches;
  bool versionMatches;        // archive versionName == expected AND archive versionCode > installed
  bool signerMatches;         // false when signerCheckSupported == false
  bool signerCheckSupported;  // false on API < 28
  bool archiveParsed;         // false when getPackageArchiveInfo returned null
  String? detail;             // short machine code, never a path or URL
}

enum InstallOutcome {
  success,
  pendingUserAction,
  blocked,                    // device policy / Advanced Protection / verifier
  developerVerificationFailed,// API 36.1 reason extra
  cancelled,                  // user dismissed/aborted
  failed,
}

class InstallResult {
  InstallOutcome outcome;
  int statusCode;             // PackageInstaller.EXTRA_STATUS (0 when not applicable)
  String? reasonCode;         // EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON when present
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
  InstallResult installApk(String path);
}
```

**Implementation note (2026-12-30, U1-T1):** a single Pigeon `@async` return cannot deliver both the `pendingUserAction` intermediate status and the later final broadcast. The committed schema therefore keeps every drafted type and field verbatim and adds one method: `@async InstallResult awaitInstallResult();`. `installApk` returns the first status broadcast; when it is `pendingUserAction`, the receiver has launched the system dialog and Dart calls `awaitInstallResult()` to receive the final outcome (`success` / `cancelled` / `blocked` / `developerVerificationFailed` / `failed`), including a final status that arrives before `awaitInstallResult()` is called. If the first status is already final (API 24–30, or a failure before the dialog), `installApk` returns it directly. The `developerVerificationFailed` receiver path launches `EXTRA_INTENT` best-effort with `FLAG_ACTIVITY_NEW_TASK` when the OS provides one so the system can explain the failure; `InstallResult` keeps the drafted three fields (`outcome`, `statusCode`, `reasonCode`).

Kotlin rules:
- `@async` Pigeon methods are generated as Kotlin `suspend fun` (Pigeon 29); perform hashing, archive parsing, and session file copy inside `withContext(Dispatchers.IO)` — never on the main thread.
- `getAppVersion`: `PackageManager.getPackageInfo(packageName, 0)` → `versionName`, `longVersionCode` (Long; avoid int overflow assumptions).
- `getFreeStorageBytes`: `StatFs(filesDir.absolutePath).availableBytes`.
- `canRequestPackageInstalls`: API 26+ `canRequestPackageInstalls()`, API 24–25 → `true` (global "Unknown sources" toggle; the installer handles refusal).
- `openInstallPermissionSettings`: `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` with `package:` URI (API 26+); API 24–25 → `Settings.ACTION_SECURITY_SETTINGS`; add `FLAG_ACTIVITY_NEW_TASK`.
- `verifyApk`:
  - stream the file once → SHA-256 compare (case-insensitive) against `expectedSha256`;
  - `getPackageArchiveInfo`: on API 28+ use flags `GET_SIGNING_CERTIFICATES or GET_SIGNATURES` (the OR is required on Android 13; harmless on 28–32); if `signingInfo == null` on API 28+, fall back to `signatures`; on API 24–27 use `GET_SIGNATURES` only;
  - `archiveParsed = archive != null`; a `null` archive is a hard verification failure (all matches false, `detail = "parse_failed"`);
  - check `archive.packageName == expectedPackage`, `archive.versionName == expectedVersionName`, and `archive.longVersionCode > installedLongVersionCode`;
  - on API 28+: require exactly one signer (`signingInfo.hasMultipleSigners() == false` → `signingInfo.apkContentsSigners`, or `archive.signatures` fallback) whose certificate SHA-256 equals the pinned constant `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b`; `signerCheckSupported = true`;
  - on API 24–27: `signerCheckSupported = false`, `signerMatches = false` and let the Dart layer decide (OS enforces signer match on install).
- `installApk`:
  - `PackageInstaller.SessionParams(MODE_FULL_INSTALL)` + `setAppPackageName(context.packageName)`;
  - on API 31+: `setRequireUserAction(USER_ACTION_REQUIRED)` — explicit user confirmation, never a silent install; **never** declare `UPDATE_PACKAGES_WITHOUT_USER_ACTION`;
  - on API 33+: `setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)`;
  - `createSession`, `openSession`, copy file bytes on `Dispatchers.IO`, `fsync`, close;
  - `PendingIntent.getBroadcast(context, sessionId, Intent(context, UpdateInstallReceiver::class.java), FLAG_MUTABLE | FLAG_UPDATE_CURRENT)` (API 31+) / `FLAG_UPDATE_CURRENT` below — the intent is explicit (required for `FLAG_MUTABLE` on Android 14+);
  - `commit(pendingIntent.intentSender)`; the Pigeon `@async` call completes when the receiver delivers a status.
- `UpdateInstallReceiver` (declared in the plugin manifest, `android:exported="false"`, explicit component):
  - `STATUS_SUCCESS` → `success`;
  - `STATUS_PENDING_USER_ACTION` → start `EXTRA_INTENT` immediately with `FLAG_ACTIVITY_NEW_TASK` (and `EXTRA_NOT_UNKNOWN_SOURCE = true`) because the user is actively in the app; report `pendingUserAction` to Dart (the final result arrives in a later broadcast);
  - `STATUS_FAILURE_BLOCKED` → `blocked` (device policy, Play Protect/verifier, Android 16 Advanced Protection Mode);
  - `STATUS_FAILURE_ABORTED` + `PackageInstaller.EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` (API 36.1+) → `developerVerificationFailed` + `reasonCode` (expose `EXTRA_INTENT` presence so the UI can let the OS explain);
  - other `STATUS_FAILURE_ABORTED` → `cancelled`; other `STATUS_FAILURE_*` → `failed(statusCode)`;
  - never log paths or exception strings that contain paths.
- Process-death note: if the app process is killed while the system dialog is open or during install, Android still completes (or cancels) the session; the app cannot receive that broadcast. Recovery is handled on next launch by the Dart startup reconciliation in §3.4 (never assume the in-memory result is the source of truth).
- Plugin manifest: only the receiver. App manifest adds `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />` only. No `FileProvider`, no `QUERY_ADVANCED_PROTECTION_MODE`.
- R8: plugin `consumerProguardFiles("proguard-rules.pro")` keeps `dev.brickvpn.updater.**` (same pattern as `vpn_engine_android`); verify `proguard_r8_hardening_test.dart` still passes.

### 3.4 Update flow / state machine (Dart)

States (sealed): `idle`, `checking`, `upToDate`, `available(UpdateInfo)`, `downloading(UpdateInfo, progress)`, `verifying`, `readyToInstall(UpdateInfo, apkPath)`, `awaitingPermission` (unknown-sources permission missing), `installing` (session written, system dialog requested), `awaitingUserConfirmation` (system install dialog is showing), `failed(UpdateFailure)`.

- `check({force})`:
  - throttle via `lastUpdateCheckAt` (24 h) unless `force`; single-flight; offline → silent no-op for auto check, explicit error for manual check;
  - `lastUpdateCheckAt` is written **only after a successful manifest fetch**;
  - on success the manifest JSON is cached in app-private storage (`<appSupport>/updates/update.json`) so the banner survives restarts and offline launches.
- `download()`:
  - free-space precheck: `getFreeStorageBytes() >= 2 * asset.size + 64 MiB` (the `.part`/final file plus PackageInstaller's staged copy plus filesystem headroom);
  - streams to `<appSupport>/updates/brick-<version>-<abi>.apk.part`, renames on success; computes SHA-256 during streaming; on mismatch/size mismatch/network failure deletes the part file and transitions to `failed` with retry;
  - persists a `PendingUpdate` record (version, tag, asset key, expected sha256/size, final apk path) when the file is verified.
- `verify()` → calls native `verifyApk` (hash + package + version + signer on API 28+); any mismatch deletes the file and fails; on API 24–27 requires `hashMatches && packageMatches && versionMatches` and `signerCheckSupported == false` (OS enforces the signer on install).
- `install()`:
  - if `!canRequestPackageInstalls()` → `awaitingPermission` + open system settings; re-check on app resume (`WidgetsBindingObserver`); granting the permission may recreate the activity/process — state must be reconstructible from disk (see reconciliation);
  - else → `installing`, call native `installApk(path)`; on `pendingUserAction` → `awaitingUserConfirmation` (system dialog visible); on `success` the app process is replaced by the system; on `blocked` / `developerVerificationFailed` / `cancelled` / `failed` → `failed` with a distinct user message (never delete the APK on `cancelled`/`blocked` so the user can retry).
- `skip()` → stores `skippedUpdateVersion`; `later()` only dismisses UI.
- **Startup reconciliation (`reconcileOnStartup()`), runs before the first check and before any cleanup:**
  1. Read installed version (`getAppVersion`) and the cached manifest + `PendingUpdate` record.
  2. If installed version ≥ pending/cached version → the update succeeded (or the user updated manually): delete the APK + `PendingUpdate`, clear `readyToInstall`, state = `upToDate` (or `idle` if no manifest cache).
  3. Else if the pending APK file exists with expected size → re-verify (hash + signature via `verifyApk`) → `readyToInstall` (the user can install immediately after restart without re-downloading).
  4. Else if the cached manifest advertises a newer version and it is not skipped → `available` immediately (banner visible even offline); the throttled check still refreshes when stale.
  5. Cleanup only then: delete `.part` files and APKs not referenced by the surviving `PendingUpdate` / active operation.
- **Concurrency:** all operations (`check`, `download`, `verify`, `install`, `cancel`, `reconcile`, `cleanup`) are serialized through one operation queue/mutex in the controller; cleanup never runs while a download/verify/install is active and never deletes the active path; double-taps are no-ops (single-flight).

### 3.5 Security model

- Pinned signer certificate SHA-256: `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b` (const in app + native plugin; must match `docs/verifying-releases.md` and `release.yml`).
- Manifest and APK over HTTPS only, re-checked on every redirect hop, bounded hops, timeouts, byte caps; allowed hosts: `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `raw.githubusercontent.com`, `cdn.jsdelivr.net`.
- No device identifiers, no telemetry, no query parameters added by the app; plain GET only; never log manifest/APK URLs (signed query strings), file paths, or exception strings that may embed them.
- Untrusted input: manifest body, cached manifest file, APK bytes, native replies — all validated; parser is pure and bounded; APK path comes only from app-private storage.
- Storage: app-private support directory only (`path_provider` `getApplicationSupportDirectory()`), never external/shared storage. Cached manifest and `PendingUpdate` are non-secret metadata.
- `AppPreferences` additions are `None`/`Low` sensitivity only: `brick.preferences.last_update_check_at` (int, UTC ms), `brick.preferences.skipped_update_version` (string), `brick.preferences.pending_update` (JSON string of version/tag/asset/path/sha256/size) or equivalent file-based record.
- **Adversarial verification test suite (mandatory):** tests feed a tampered manifest (bad schema/channel/hash/size), malicious URLs (http, other host, path traversal, query/fragment, userinfo), an APK with a different signer, an APK with a different package name, an APK with an older/same version, and a hash-mismatched file — and assert that none of them reaches the `install` step.

### 3.6 Performance budget

- No network during `AppBootstrap.init`; auto check runs post-frame from `AppShell.initState` (same pattern as directory sync) and is fire-and-forget with a 10 s timeout.
- APK download is fully streaming (64 KiB chunks → `IOSink`, incremental `crypto` SHA-256); never buffer the APK in memory (78–228 MB). Progress events throttled to ≤ 4/s.
- Native `verifyApk` / `installApk` run on `Dispatchers.IO`; Dart awaits a Pigeon async reply.
- No background service/WorkManager in v1: if the process dies mid-download, the `.part` file is deleted at next startup and the user retries.
- No resume in v1 (Range handling across proxies is unreliable; avoids append-corruption bugs).

### 3.7 UX (v1)

- **Settings → Diagnostics & About:** version tile shows real installed version (`versionName` from native, not hardcoded), plus a new "Check for updates" row with state subtitle (checking / up to date / update available / downloading % / ready to install / installing / error) and a badge when an update is available.
- **In-app banner** on Home (dismissible "Later") when an update is available; tap opens the update sheet. The banner persists across app restarts via the cached manifest (`available`) and across restarts during install via reconciliation (`readyToInstall`).
- **Update sheet/dialog:** version + release notes + APK size + actions: **Download**, **Later**, **Skip this version**.
- **Downloading:** progress bar + percentage + Cancel.
- **Ready to install:** **Install** button; if unknown-sources permission missing → explain + button to open system settings, re-check on resume.
- **System confirmation:** after tapping Install, the Android confirmation dialog appears (`awaitingUserConfirmation`); dismissing it returns to `readyToInstall`/`failed(cancelled)` with the APK kept for retry.
- **VPN hint:** if disconnected when the user starts a download, show a short inline note: "برای دانلود مطمئن‌تر توصیه می‌شود VPN روشن باشد" (non-blocking).
- **Errors:** via `AppFeedback.showError` + `ErrorMapper` (`HasUserMessage`); distinct messages for `blocked` (device policy / Advanced Protection), `developerVerificationFailed` (API 36.1; explains that users outside Iran may need Android's advanced flow/ADB), `unsupportedDevice`, download/verify failures; retry available.
- No system notification in v1; no forced update.

### 3.8 Localization

New keys under `updater.*` in both `apps/mobile/assets/translations/en.json` and `fa.json`, mirrored in `localization_test_harness.dart`. Planned keys: `updater.check_for_updates`, `updater.checking`, `updater.up_to_date`, `updater.update_available`, `updater.version_available`, `updater.download`, `updater.later`, `updater.skip_version`, `updater.downloading`, `updater.cancel`, `updater.verify_failed`, `updater.download_failed`, `updater.install`, `updater.ready_to_install`, `updater.installing`, `updater.install_cancelled`, `updater.permission_title`, `updater.permission_body`, `updater.open_settings`, `updater.vpn_hint`, `updater.install_failed`, `updater.install_blocked`, `updater.install_blocked_advanced_protection`, `updater.install_blocked_verification`, `updater.unsupported_device`, `updater.notes_title`, `updater.retry`, `updater.open_release_page`. U2-T4's failure messages additionally require `updater.check_failed` and `updater.offline`.

### 3.9 Release pipeline changes

`.github/workflows/release.yml`:
1. `actions/checkout@v6` with **`fetch-depth: 0`** (needed to compute `git log` between the previous tag and this tag; default shallow fetch breaks it).
2. `concurrency: { group: release-${{ github.ref }}, cancel-in-progress: false }` so re-runs for the same tag are serialized.
3. Guard: tag matches `^v[0-9]+\.[0-9]+\.[0-9]+$`; equals `version:` in `apps/mobile/pubspec.yaml` before `+`.
4. Existing build / R8 check / signature verification / `SHA256SUMS.txt` steps unchanged.
5. Notes source: `RELEASE_NOTES.md` at repo root if present, else `git log --pretty='- %s' <previous-tag>..<tag>` (capped at 8 KiB).
6. New step: `dart run scripts/generate_update_manifest.dart --sums <SHA256SUMS.txt> --pubspec apps/mobile/pubspec.yaml --tag "$GITHUB_REF_NAME" --notes-file <notes> --published-at <utc> --base-url "https://github.com/Ajorvpn/brick/releases/download/$GITHUB_REF_NAME" --out update.json` (script has a `--self-test` mode used by CI). Output filename is always `update.json`.
7. Release step: `softprops/action-gh-release@v2` with `prerelease: false` and `update.json` added to `files`.
8. New step (after release succeeds): publish `update.json` to the orphan branch `updates` using the workflow token (`contents: write` already set; no new secret; `ci.yml` does not run on `updates` pushes and `GITHUB_TOKEN` pushes never trigger workflows):
   - **Rollback guard:** fetch `origin/updates` if it exists; if its `update.json` has `build >= new build`, abort with an error (prevents re-running an old tag from downgrading the manifest). A manual `FORCE_UPDATE_MANIFEST=true` env is not added in v1; the human can edit the branch directly if ever needed.
   - Push using an orphan worktree/checkout so `master` history is untouched:
     ```bash
     git fetch origin updates || true
     git checkout --orphan updates-tmp
     git rm -rf . >/dev/null
     # write the generated update.json
     git add update.json
     git commit -m "chore(updater): publish update.json for ${GITHUB_REF_NAME}"
     git push origin HEAD:refs/heads/updates
     ```
   - Branch protection note: if the repo later protects `updates`, the workflow token push may be rejected; the human then creates the branch once manually or grants the Actions bot an exception. First run creates the branch.
9. `softprops/action-gh-release` stays at `@v2` (latest is v3.1.1; bumping actions is out of scope).

### 3.10 Version display fix

- Add `appVersionProvider` (Pigeon `getAppVersion()`, injectable for tests) and replace `_appVersion` (`settings_screen.dart:20`, used at lines 318, 778, 1924) with the provider value; update `p11_t4_settings_screen_test.dart` (asserts `'v0.4.0'` at line 134 and `'0.4.0'` at line 244) to override the provider with a fake version.

---

## 4. Task breakdown

### Phase U0 — Release pipeline, audit, docs (no app feature code)

#### U0-T0 — Version single-source audit cleanup + P8-T4 scope record

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** Remove every stale hardcoded version/claim found in §2 (except `_appVersion`, owned by U3-T1) and record the approved P8-T4 scope amendment in the project governance docs.
- **Scope:** Included: `packages/config_parser/lib/src/subscription/subscription_fetcher.dart` + `packages/config_parser/test/subscription_fetcher_test.dart` (UA `'BrickVPN/1.0'` → version-agnostic `'BrickVPN'`); `scripts/prepare_github_release_bundle.sh` (derive expected versionName/versionCode/tag from `apps/mobile/pubspec.yaml` instead of `1.0.0`/`2001`/`v1.0.0`); `README.md` (current status + link to releases page; keep required test substrings); `AI_ROLES/ROADMAP.md` (add a short "Phase U — In-App Updater" pointer to this file and amend P8-T4's Excluded line with a dated note that the human approved in-app self-update on 2026-12-29); `AI_ROLES/PROJECT_STATE.md` (current snapshot entry). Excluded: `apps/mobile/lib/**` (U3-T1), asset-size tables in `docs/verifying-releases.md` (U0-T4), historical `docs/release/*v1.0.0*` files.
- **Acceptance Criteria:**
  - [x] No stale hardcoded version literal remains in code/scripts owned by this task (`rg "BrickVPN/1\.0|versionName=\"1\.0\.0\"|versionCode=\"2001\"|v1\.0\.0"` returns only historical docs; the signing-doc example is fixed in U0-T4).
  - [x] `scripts/prepare_github_release_bundle.sh` computes expected version/tag from pubspec and still passes the `github_release_readiness_test.dart` contract (update the test only if the doc/script contract deliberately changes).
  - [x] `README.md` reflects the actual latest release (`v0.4.x`) while keeping all substrings required by `github_release_readiness_test.dart`.
  - [x] `ROADMAP.md` records the P8-T4 amendment and links this file; `PROJECT_STATE.md` updated.
  - [x] `melos run analyze --no-select` and affected package tests pass. (`dart run melos exec -- flutter analyze .` — all packages clean; `packages/config_parser` `dart test test/subscription_fetcher_test.dart` 32/32; `github_release_readiness_test.dart`, `phase10_mvp_milestone_closeout_test.dart`, `release_signing_security_test.dart`, `phase11_ui_ux_closeout_test.dart` all pass.)

#### U0-T1 — Release tag/version guard, stable-only release, concurrency

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** `release.yml` rejects tags that are not stable `vX.Y.Z` or do not match the app version, serializes runs, and publishes releases as non-prerelease.
- **Scope:** Included: `.github/workflows/release.yml`. Excluded: any Dart/Kotlin code, `ci.yml`.
- **Acceptance Criteria:**
  - [x] A step fails fast when `GITHUB_REF_NAME` does not match `^v[0-9]+\.[0-9]+\.[0-9]+$` or its `X.Y.Z` differs from `apps/mobile/pubspec.yaml` `version:` (before `+`). (Guard also rejects non-positive build numbers; tested locally against `v0.4.2`, `v0.4.2-beta`, `v0.4.3`, `v1.0.0`, `v0.4.2+5`.)
  - [x] `softprops/action-gh-release@v2` gets `prerelease: false`.
  - [x] `fetch-depth: 0` on checkout and `concurrency` group for the release workflow.
  - [x] Workflow remains valid YAML and all existing steps keep their behavior.
- **Notes for Agent:** Do not add secrets; `permissions: contents: write` already exists. Keep `v0.4.2` untouched.

#### U0-T2 — `update.json` generator script

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** A deterministic, dependency-free Dart CLI generates the schema-v1 manifest from `SHA256SUMS.txt`, pubspec, tag, notes, and publish time, with a self-test mode.
- **Scope:** Included: `scripts/generate_update_manifest.dart`, a CI check step in `.github/workflows/ci.yml` (self-test only). Excluded: app code, release publishing.
- **Acceptance Criteria:**
  - [x] Produces the exact JSON shape in §3.1 with keys sorted deterministically and a trailing newline; output filename is always `update.json`.
  - [x] Reads SHA-256 and size for `app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`, `app-release.apk`; fails if any is missing.
  - [x] `--self-test` runs in CI and covers: happy path, missing asset, bad hash, tag/pubspec mismatch, notes truncation, all-four-assets requirement. (13 self-test cases; also covers base-URL hardening, UTF-8 byte cap, non-UTC timestamps, pubspec without build number.)
  - [x] No third-party dependencies (`dart:io`, `dart:convert` only); SPDX header present.
- **Notes for Agent:** Sizes come from the actual files (the sums file only has hashes and names). Never include absolute paths in output. The asset filename `update.json` must never change (it is part of the `/releases/latest/download/update.json` URL).

#### U0-T3 — Publish `update.json` with every release

- **Status:** Ready for Human Review
- **Depends On:** U0-T1, U0-T2
- **Objective:** Each stable release attaches `update.json` and publishes the same file to the `updates` branch, automatically, idempotently, and without ever rolling the manifest backward.
- **Scope:** Included: `.github/workflows/release.yml`. Excluded: app code; branch protection changes.
- **Acceptance Criteria:**
  - [x] Release notes file is prepared (root `RELEASE_NOTES.md` if present, else `git log --pretty='- %s' <previous-tag>..<tag>`, ≤ 8 KiB) using `fetch-depth: 0`.
  - [x] `update.json` is generated and added to the release assets.
  - [x] After release creation, `update.json` is committed to the orphan `updates` branch and pushed using the workflow token (first run creates the branch; later runs replace the file; `master` history untouched). (Orphan commit built with `hash-object`/`mktree`/`commit-tree` so the checkout is never modified; push uses `--force-with-lease` against the fetched `updates` SHA so a concurrent run cannot be clobbered.)
  - [x] Rollback guard: if the existing `updates` manifest has `build >=` the new build, the push step aborts with a clear error. (Implementation note: an exact re-publish — same build, schema, channel, version, tag, and asset hashes/sizes — exits 0 as an idempotent no-op so a same-tag re-run does not fail; a higher existing build or a same build with different artifacts aborts with a clear error.)
  - [x] Re-running the workflow for the same tag does not fail on the branch push (concurrency serializes; rollback guard stops regressions). (Verified locally with a bare-remote simulation: first publish creates an orphan `updates` branch containing only `update.json`, `master` unchanged; identical re-publish is a no-op; higher build replaces; lower build and same-build-different-artifacts abort; lease mismatch rejects the push.)
- **Notes for Agent:** Use the explicit orphan-branch commands in §3.9. Document the branch-protection caveat in a workflow comment.

#### U0-T4 — Release/verification docs update

- **Status:** Ready for Human Review
- **Depends On:** U0-T3
- **Objective:** `docs/verifying-releases.md` and the signing doc reflect reality: manifest URLs, actual artifact sizes, and `release.yml` (not `ci.yml`).
- **Scope:** Included: `docs/verifying-releases.md` (manifest URLs, how the app verifies hash + signature, updated sizes from §2), `docs/release-signing-and-key-recovery.md:60` (`ci.yml` → `release.yml`, generic tag example), `AI_ROLES/UPDATER_ROADMAP.md`. Excluded: other docs (U4-T2).
- **Acceptance Criteria:**
  - [x] Documents the three manifest URLs and the verification chain (SHA-256 + pinned signer cert). (`docs/verifying-releases.md` §4 covers the three fetch URLs, manifest fields, the five in-app verification steps, and manual manifest verification.)
  - [x] Artifact size table matches the actual v0.4.2 sizes (or clearly says "approx., varies by release"). (Both `docs/verifying-releases.md` and `README.md` show v0.4.2 sizes: ~78/73/83/228/169 MB with the "approx., varies by release" note.)
  - [x] `docs/release-signing-and-key-recovery.md` points to `release.yml`.
  - [x] `AI_ROLES/UPDATER_ROADMAP.md` statuses reflect completed U0 tasks. (U0-T0..U0-T4 are `Ready for Human Review`; the agent never marks `Completed`.)

### Phase U1 — Native plugin `packages/app_updater_android`

#### U1-T1 — Plugin scaffold, Pigeon schema, generated code

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** A new Flutter Android platform plugin package exists with a committed Pigeon API, workspace wiring, and a minimal compiling Kotlin plugin class.
- **Scope:** Included: `packages/app_updater_android/**`, root `pubspec.yaml` workspace list. Excluded: `apps/mobile/**`.
- **Acceptance Criteria:**
  - [x] Package follows `vpn_engine_android` conventions (`resolution: workspace`, AGP 9.1.0 config, **`compileSdk 37`**, `minSdk 24`, pigeon 29.0.6 dev dep, manual codegen command documented in `pigeons/updater_api.dart`, `consumerProguardFiles("proguard-rules.pro")`). (Standalone `./gradlew compileDebugKotlin` succeeds; `android.suppressUnsupportedCompileSdk=37` mirrors the app.)
  - [x] Pigeon schema matches §3.3 including `AppVersionInfo`, `ApkVerificationResult`, `InstallOutcome`, `InstallResult`, `@async` methods. (Adds `awaitInstallResult` for the two-phase install completion documented in the §3.3 implementation note; all drafted types/fields are unchanged.)
  - [x] Generated `.g.dart`/`.g.kt` committed; Dart barrel exposes the typed API; `flutter analyze` clean; Dart tests for the wrapper exist (fake host API). (8/8 Dart tests pass; `flutter analyze` clean with `very_good_analysis`.)
- **Notes for Agent:** Pigeon codegen command: `cd packages/app_updater_android && dart run pigeon` (run with Flutter's Dart on `PATH`). Do not hand-write MethodChannel names. Keep Pigeon at 29.0.6 (do not bump to 31.x).

#### U1-T2 — Kotlin implementation: version, ABI, storage, permission, verification, install

- **Status:** Ready for Human Review
- **Depends On:** U1-T1
- **Objective:** The plugin implements every Pigeon method per §3.3, including the `PackageInstaller` flow and signer pinning.
- **Scope:** Included: `packages/app_updater_android/android/**`, `apps/mobile/android/app/src/main/AndroidManifest.xml` (`REQUEST_INSTALL_PACKAGES` only), `apps/mobile/test/supply_chain_and_manifest_security_test.dart` (allowlist update). Excluded: UI/Dart feature code; `vpn_engine_android`.
- **Acceptance Criteria:**
  - [x] All Pigeon methods implemented; `@async` methods are Kotlin `suspend fun` and run hashing/archive parsing/session copy inside `withContext(Dispatchers.IO)`.
  - [x] `getAppVersion` returns `longVersionCode` (Long) and `versionName`. (Verified on device API 29 against `PackageManager`.)
  - [x] `verifyApk` returns structured flags; `archiveParsed == false` on null archive is a failure; on API 28+ uses `GET_SIGNING_CERTIFICATES or GET_SIGNATURES` (Android 13 bug) with `signatures` fallback; a mismatching signer fails; on API 24–27 reports `signerCheckSupported = false`; checks `packageName`, `versionName`, and `archive.longVersionCode > installedLongVersionCode`. (Unit tests + on-device self-APK verification on SM-A205F API 29: hash/package/version/parse/signer behavior verified; API 24–27 branch covered by pure logic tests.)
  - [x] `installApk` checks `canRequestPackageInstalls()` and fails fast with `failed`/status 0 before creating a session if permission is absent; uses `PackageInstaller` with `setAppPackageName`, **`USER_ACTION_REQUIRED`** on API 31+, `setPackageSource(PACKAGE_SOURCE_DOWNLOADED_FILE)` on API 33+, explicit receiver `PendingIntent` with `FLAG_MUTABLE | FLAG_UPDATE_CURRENT` on API 31+, manifest receiver `exported="false"`, and handles `STATUS_PENDING_USER_ACTION` by launching `EXTRA_INTENT` immediately. (Real system confirmation/cancel/self-update flow verified on SM-A205F API 29 in U4-T1; missing/empty-file and missing-permission paths verified in device tests.)
  - [x] Receiver maps `STATUS_SUCCESS` → `success`; `STATUS_PENDING_USER_ACTION` → `pendingUserAction`; `STATUS_FAILURE_BLOCKED` → `blocked`; `STATUS_FAILURE_ABORTED` + `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` (API 36.1+) → `developerVerificationFailed` + `reasonCode`; other aborted → `cancelled`; other failures → `failed`. (8 JVM mapping tests, including reason extra and unknown status codes.)
  - [x] `UPDATE_PACKAGES_WITHOUT_USER_ACTION` and `QUERY_ADVANCED_PROTECTION_MODE` are not declared; no `FileProvider` added. (Asserted against the comment-stripped plugin manifest; verified in the built debug APK manifest.)
  - [x] Manifest security test updated deliberately (allowlist adds `REQUEST_INSTALL_PACKAGES`; `INSTALL_PACKAGES` stays prohibited); all existing security tests pass. (Plugin manifest added to the scanned set; 43 affected mobile tests pass.)
  - [x] `cd apps/mobile && flutter build apk --debug` succeeds; `proguard_r8_hardening_test.dart` still passes with the plugin consumer rules. (Debug APK built; `dev.brickvpn.updater.UpdateInstallReceiver` exported=false, `REQUEST_INSTALL_PACKAGES`, updater classes, and plugin registrant verified inside the APK; R8 test extended with updater consumer-rule assertions.)
  - [x] Kotlin JVM unit tests cover pure logic that does not need a device (receiver status-code mapping incl. reason extra, version/semver helpers). (20 JVM tests pass; plus 12 on-device instrumentation tests on SM-A205F API 29 pass.)

**Implementation notes (2026-12-30):** Also wired `app_updater_android` into `apps/mobile/pubspec.yaml` as a path dependency (pubspec-only, like P3-T11's `vpn_engine_android` wiring) so the app debug build compiles the plugin and exports its consumer R8 rules, and added `android/src/androidTest/` (12 device tests; the test manifest mirrors the app's `REQUEST_INSTALL_PACKAGES` permission because the plugin manifest deliberately declares none). `installApk`/`awaitInstallResult` use the two-phase completion documented in §3.3; on `developerVerificationFailed`, the receiver launches `EXTRA_INTENT` best-effort so the OS can explain. U4-T1 added a native `canRequestPackageInstalls()` fast-fail guard and its device test after API 29 testing showed that cancelling the system's blocked-permission dialog sends no final status. Follow-up for U4-T2: disclose `REQUEST_INSTALL_PACKAGES` in `docs/privacy-policy.md` and the store-listing permission list/tests.
- **Notes for Agent:** Never log file paths. `PendingIntent` intent must be explicit (Android 14+ requirement for `FLAG_MUTABLE`). Device behavior to verify in U4-T1: whether granting "Install unknown apps" recreates the activity/process.

### Phase U2 — Dart domain/data (`apps/mobile/lib/features/updater/`)

#### U2-T1 — Domain models, manifest parser, semver compare, ABI selection, compile-time config

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** Pure-Dart, framework-free models and rules for update manifests, version comparison, ABI selection, and the compile-time repo configuration.
- **Scope:** Included: `apps/mobile/lib/features/updater/domain/**`, tests under `apps/mobile/test/updater/`. Excluded: presentation, native, I/O.
- **Acceptance Criteria:**
  - [x] `UpdateManifest`, `UpdateAsset`, `UpdateInfo` entities; parser implements §3.1 rules (rejects bad schema/channel/host/URL/hash/size; **requires all four assets**; ignores unknown keys; caps notes).
  - [x] `compareSemver` handles major/minor/patch ordering; malformed strings return a typed failure.
  - [x] `selectAsset({required abis, required assets, required installedVersionCode})` implements §3.2: exact ABI for split installs, never universal for split installs, universal allowed only for universal installs, `unsupportedDevice` when no match; expected versionCode computed and rejected if `<= installedVersionCode`.
  - [x] Compile-time config: `kUpdaterRepo = String.fromEnvironment('BRICK_UPDATER_REPO', defaultValue: 'Ajorvpn/brick')`; manifest URLs and asset URL allowlist derive from it; only `https` and `github.com` paths under `/<repo>/releases/download/` accepted.
  - [x] No Flutter imports in `domain/`; tests cover happy paths, the universal-downgrade trap, and hostile inputs.
- **Notes for Agent:** Use `shared_utils` `Result`/`Ok`/`Err`; no `dynamic` casts; SPDX headers.
- **Implementation note (2026-12-30, U2-T1):** Added `domain/` pure-Dart files `updater_config.dart`, `update_manifest.dart`, `semver.dart`, `asset_selection.dart`, `update_info.dart`, and `pending_update.dart` (the `PendingUpdate` record model + strict JSON codec consumed by U2-T3/U2-T4). `selectAsset` keeps the AC's named parameters and adds `required int build` because the expected `versionCode` is `offset * 1000 + build` and `assets` alone cannot supply it. The parser also enforces a 32-level JSON nesting cap and rejects control characters in raw asset URL strings before `Uri.tryParse`; `PendingUpdate` enforces a 16-level cap and absolute/traversal-free path syntax (containment is re-validated in U2-T2 storage). `meta: ^1.19.0` was added as a direct app dependency for `@immutable` on pure-Dart value classes (already present transitively). Verified: 54/54 `apps/mobile/test/updater` tests pass; `flutter analyze lib/features/updater test/updater` clean; `dart format` clean.

#### U2-T2 — Hardened manifest fetcher, cache, streaming APK downloader

- **Status:** Ready for Human Review
- **Depends On:** U2-T1
- **Objective:** Network layer that fetches the manifest from the three sources with failover, caches it, and downloads the APK to app-private storage with progress and incremental SHA-256.
- **Scope:** Included: `apps/mobile/lib/features/updater/data/**`, `apps/mobile/pubspec.yaml` (`crypto: ^3.0.8` and `convert: ^3.1.2` direct deps; both dart.dev, BSD-3), tests. Excluded: UI; native plugin.
- **Acceptance Criteria:**
  - [x] Manifest fetcher tries the three URLs derived from `BRICK_UPDATER_REPO` in order, HTTPS-only on every hop, redirect cap, 10 s timeout, 64 KiB body cap, 200-only; returns typed failure; never throws; never logs URLs.
  - [x] Successful manifest is written atomically to `<appSupport>/updates/update.json` (temp + rename) and exposed for startup reconciliation; corrupt cached file is ignored and deleted.
  - [x] Downloader streams 64 KiB chunks to `<appSupport>/updates/<name>.part`, computes SHA-256 incrementally with `sha256.startChunkedConversion` + `AccumulatorSink<Digest>`, enforces size cap and free-space precheck (`getFreeStorageBytes` ≥ `2 * size + 64 MiB`), reports throttled progress (≤ 4/s), renames to final path only on success, deletes `.part` on cancel/error.
  - [x] Download URL validation: https, host `github.com`, path prefix `/<repo>/releases/download/`, no query/fragment.
  - [x] Unit tests use fake transport + temp directories; cover failover, timeout, size cap, hash mismatch, cancellation, redirect downgrade rejection, cache write/corruption.
- **Notes for Agent:** Do not reuse `SubscriptionFetcher` for the APK (it buffers in memory). Use `path_provider` `getApplicationSupportDirectory()`. Never leave a partially written cache/manifest.
- **Implementation note (2026-12-30, U2-T2):** Added `data/services/` files `updater_http_transport.dart` (`HttpClientUpdaterTransport`: `followRedirects=false`, `autoUncompress=false`, default TLS validation, no redirect following), `updater_utf8.dart` (strict UTF-8 + BOM strip), `updater_storage.dart` (canonical `<appSupport>/updates` containment, symlink rejection, exclusive-temp + fsync + atomic rename cache writes, bounded regular-file reads, safe APK path resolution, safe cleanup, never deletes directories/cache/keep-set), `update_manifest_fetcher.dart` (three-mirror failover, per-hop HTTPS/host/port/userinfo/fragment policy, 3-redirect cap, whole-attempt 10 s timeout, 64 KiB incremental cap, 200-only, identity encoding, typed failures without URLs/exceptions, late-response body discard), `update_manifest_cache.dart` (validated atomic cache; corrupt/tampered/oversized/symlinked cache deleted), and `apk_downloader.dart` (64 KiB buffered streaming to `.part`, `sha256.startChunkedConversion` + `AccumulatorSink<Digest>`, `2 * size + 64 MiB` free-space precheck, content-length/expected-size cap, 250 ms progress throttle, 10 s header + 30 s stall timeouts, prompt cancellation via broadcast signal, fsync + hash + size verification before atomic rename, `.part` deletion on cancel/error, redirect/URL policy). Added direct deps `crypto: ^3.0.8`, `convert: ^3.1.2`; `crypto` moved 3.0.7 → 3.0.8. Verified: 54 new data-layer tests (108 total updater tests) pass; `flutter analyze lib/features/updater test/updater` clean; `dart format` clean. Note: Dart lacks directory-handle-relative no-follow operations; symlink checks plus app-private storage are defense-in-depth, not a kernel-enforced TOCTOU boundary.

#### U2-T3 — Preferences: last check time, skipped version, pending update

- **Status:** Ready for Human Review
- **Depends On:** —
- **Objective:** Persist `lastUpdateCheckAt`, `skippedUpdateVersion`, and the `PendingUpdate` record in the existing non-secret preferences repository.
- **Scope:** Included: `apps/mobile/lib/core/data/repositories/app_preferences_repository.dart` (interface + SharedPreferences + Fake), `apps/mobile/test/app_preferences_repository_test.dart`. Excluded: other repositories.
- **Acceptance Criteria:**
  - [x] New getters/setters on the interface, both implementations, and Fake; keys match §3.5.
  - [x] Existing preference tests pass; new round-trip/default/corrupt-JSON tests added.
- **Notes for Agent:** Only `None`/`Low` sensitivity data — see the security boundary comment at the top of the file.
- **Implementation note (2026-12-30, U2-T3):** Extended `AppPreferencesRepository`, `SharedPreferencesAppPreferencesRepository`, and `FakeAppPreferencesRepository` with `getLastUpdateCheckAt`/`setLastUpdateCheckAt` (UTC epoch ms; negative stored values treated as missing), `getSkippedUpdateVersion`/`setSkippedUpdateVersion` (trimmed; `null`/empty clears), and `getPendingUpdateJson`/`setPendingUpdateJson` (stored under exact §3.5 keys `brick.preferences.last_update_check_at`, `brick.preferences.skipped_update_version`, `brick.preferences.pending_update`). The pending JSON getter performs a structural-only check (syntax, 4096-char cap, object shape, non-empty string `version`/`tag`/`asset`/`path`/`sha256`, positive int `size`, unknown keys tolerated); corrupt/oversized values are removed and reported as `null`, while full domain validation remains in the `PendingUpdate` parser. Verified: 41/41 `app_preferences_repository_test.dart` tests pass (new Fake round-trip/corrupt tests and SharedPreferences round-trip/default/key/corrupt/oversized tests), `flutter analyze` clean, `dart format` clean.

#### U2-T4 — Update controller / state machine / startup reconciliation

- **Status:** Ready for Human Review
- **Depends On:** U2-T1, U2-T2, U2-T3, U1-T1
- **Objective:** Riverpod controller implementing §3.4 with throttling, single-flight, skip, operation serialization, download/verify/install orchestration, startup reconciliation, and safe cleanup.
- **Scope:** Included: `apps/mobile/lib/features/updater/presentation/providers/**`, domain use cases if needed, tests. Excluded: widgets/screens.
- **Acceptance Criteria:**
  - [x] `check({force})`: throttled 24 h via `lastUpdateCheckAt` (written only on successful fetch), single-flight, offline no-op for auto check; `force` bypasses throttle; cached manifest yields `available` immediately on startup even offline.
  - [x] Download → verify → ready → install transitions match §3.4, including `awaitingPermission` vs `installing` vs `awaitingUserConfirmation`; `skip` persists version and suppresses it until a newer version exists; `later` only dismisses UI.
  - [x] Startup reconciliation (§3.4) reconstructs `readyToInstall` from a surviving verified APK, clears state when the installed version already caught up, and only then cleans unreferenced files.
  - [x] All operations serialized through one queue/mutex; cleanup never deletes the active path or the pending APK; double-taps are no-ops.
  - [x] All failures map to typed `UpdateFailure` implementing `HasUserMessage` or registered in `ErrorMapper` (including `blocked`, `developerVerificationFailed`, `unsupportedDevice`, `cancelled`).
  - [x] Tests with fakes cover state transitions, throttle, skip, single-flight, reconciliation after simulated process death, failure paths, and cleanup safety.
- **Notes for Agent:** No business logic in widgets; providers via `@riverpod` codegen (manual `dart run build_runner build`).
- **Implementation note (2026-12-30, U2-T4):** Added `presentation/providers/update_state.dart` (sealed `UpdateState`: idle, checking, upToDate, available, downloading with `UpdateDownloadProgress`, verifying, readyToInstall, awaitingPermission, installing, awaitingUserConfirmation, failed; safe `toString` never includes APK paths), `update_failure.dart` (sealed `UpdateFailure implements HasUserMessage` with kinds offline/checkFailed/downloadFailed/verifyFailed/storageFailed/unsupportedDevice/installFailed/blocked/developerVerificationFailed/cancelled; carries only enums/status codes/sanitized short codes, never paths/URLs/exceptions), and `update_controller.dart` + generated `update_controller.g.dart` (keepAlive Riverpod providers for `AppUpdater`, storage, shared transport, fetcher, cache, downloader, clock, connectivity probe, and `UpdateController`). The controller implements: 24 h throttle written only after a successful manifest fetch, auto-check offline no-op, forced manual check offline failure, single-flight checks/downloads/installs/reconcile/cleanup/skip, a single serialized operation queue, cancel token signaled outside the queue then awaited to completion, download → native `verifyApk` policy (`archiveParsed && hashMatches && packageMatches && versionMatches` plus `signerMatches` when `signerCheckSupported`; OS-enforced signer on API 24–27) → pending-record persistence → ready, permission check + re-validation before install, `pendingUserAction` → `awaitingUserConfirmation` → final outcome mapping, APK/pending retention on blocked/developerVerificationFailed/cancelled/failed with retry, skip persistence and suppression until a newer manifest, session-only `later` dismissal, startup reconciliation that reconstructs `readyToInstall` only when cache+asset+size+native verification all match, clears caught-up/stale state, exposes cached newer manifests offline, and runs cleanup last; cleanup keep-set covers cache, active paths, and pending APK (including pending records read from preferences, and aborts cleanup if the record cannot be safely parsed). Security hardening: stored pending paths are re-validated through storage containment before any delete/verify/install; native detail/reason strings are sanitized to short machine codes; external pending paths never delete outside `<appSupport>/updates`. Verified: 179/179 `apps/mobile/test/updater` tests pass (71 new controller/reconciliation/failure tests, including simulated process death and cleanup races), `flutter analyze lib/features/updater test/updater` clean, `dart format` clean. Follow-up for U3-T3: add `updater.offline` and `updater.check_failed` alongside the §3.8 keys (introduced by typed failure messages).

### Phase U3 — UI, version display, localization

#### U3-T1 — Real installed version provider + Settings fix

- **Status:** Ready for Human Review
- **Depends On:** U1-T1
- **Objective:** Replace the hardcoded `_appVersion` with the real installed version from the native plugin.
- **Scope:** Included: `apps/mobile/lib/core/providers/app_version_provider.dart` (or under `features/updater`), `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart` (line 20 constant; usages at 318, 778, 1924), `apps/mobile/test/p11_t4_settings_screen_test.dart` (lines 134, 244). Excluded: other screens.
- **Acceptance Criteria:**
  - [x] `_appVersion` constant removed; version tile, footer mark, license dialog, and about sheet show the provider value.
  - [x] Provider defaults safely in tests (override) and never crashes if the channel is unavailable.
  - [x] Updated settings test passes with a fake version (no `0.4.0` literal).
- **Implementation note (2026-12-30, U3-T1):** Added `apps/mobile/lib/features/updater/presentation/providers/app_version_provider.dart` + generated `app_version_provider.g.dart`: keepAlive `appVersionProvider` reads `AppUpdater.getAppVersion()` through `appUpdaterProvider`, trims `versionName`, falls back to `kUnknownAppVersion = '0.0.0'` on empty names or any platform error. Removed `_appVersion = '0.4.0'` from `SettingsScreen`; the footer version pill, license dialog version row, and `showLicensePage(applicationVersion:)` all render the watched provider value. Updated `p11_t4_settings_screen_test.dart` to override `appVersionProvider` with fake `1.2.3` (no `0.4.0` literals remain) and added 3 provider tests for trimmed value, empty fallback, and channel-error fallback. Verified: 8/8 settings + provider tests pass, `flutter analyze` clean, `dart format` clean.

#### U3-T2 — Updater UI (Settings row, banner, sheet, progress, install flow)

- **Status:** Ready for Human Review
- **Depends On:** U2-T4, U3-T1
- **Objective:** Implement the UX in §3.7 with the existing design system (`ui_theme` glass cards/sheets/surfaces, icons, spacing) and `AppFeedback`/`ErrorMapper`.
- **Scope:** Included: `apps/mobile/lib/features/updater/presentation/screens/**`, `widgets/**`, `apps/mobile/lib/core/presentation/widgets/app_shell.dart` (post-frame auto check + startup reconcile), `apps/mobile/lib/features/settings/presentation/screens/settings_screen.dart` (row), `apps/mobile/lib/features/connection/presentation/screens/home_screen.dart` (banner). Excluded: native plugin, domain/data.
- **Acceptance Criteria:**
  - [x] Settings row shows all states and a badge when available; manual check triggers `check(force: true)`.
  - [x] Banner appears on Home when an update is available and not skipped (including after restart from cache/reconciliation); "Later" dismisses for the session.
  - [x] Sheet shows version and notes (APK size removed by human design review on 2026-12-31); actions Download / Later / Skip; downloading shows progress + Cancel; ready shows Install; installing/awaiting confirmation shows a non-blocking progress state.
  - [x] Permission flow opens system settings and re-checks on app resume (`WidgetsBindingObserver`); install failure maps to localized message; cancelled keeps APK for retry.
  - [x] VPN hint shown when disconnected at download start (non-blocking).
  - [x] Auto check is post-frame, throttled, never blocks first frame; no network during bootstrap.
  - [x] Widget tests cover each UI state, permission flow, recovery states, and banner visibility.
- **Implementation note (2026-12-30, U3-T2):** Added `apps/mobile/lib/features/updater/presentation/widgets/update_presentation.dart` (pure state-to-UI helpers: info extraction, Settings subtitle, badge/open-sheet predicates, sheet titles, APK size formatter), `update_banner.dart` (`UpdateBanner` on Home for `available`/`readyToInstall` with session "Later" dismissal and tap-to-open sheet), and `update_sheet.dart` (`showUpdateSheet` + `UpdateSheet` covering every state, version/notes/size, Download/Later/Skip, progress + Cancel, Install, permission explanation + open-settings + `WidgetsBindingObserver` resume re-check via `install(openSettingsIfMissing: false)`, non-blocking installing/awaiting-confirmation progress, typed failure messages + blocked Advanced Protection hint, VPN hint when disconnected during downloading/verifying, and failure-kind retry mapping). Extended `update_controller.dart` + regenerated `update_controller.g.dart` with the `install({bool openSettingsIfMissing = true})` resume flag, `later()` dismissal for `readyToInstall`, and a keepAlive `updaterStartupTaskProvider` that queues `reconcileOnStartup()` then throttled `check()` under one 10 s deadline. Integrated the banner into `home_screen.dart`, the Settings row (state subtitle, badge dot, manual `check(force: true)` with `AppFeedback` error on failure, sheet for actionable/failed-download states) into the About card in `settings_screen.dart`, and post-frame fire-and-forget startup into `app_shell.dart` (failures swallowed; no network during bootstrap). Test harness `localizedApp`/`pumpLocalizedApp` gained a default `hermeticUpdater` startup no-op so existing widget tests cannot schedule real updater timers/network; updater tests opt out and override the controller. Added 6 widget/integration suites (`update_banner_test.dart`, `update_sheet_test.dart`, `update_settings_integration_test.dart`, `update_home_integration_test.dart`, `update_app_shell_startup_test.dart`, support `update_ui_test_support.dart`) plus 2 controller tests for resume-install and `later()` on ready. Verified: 213/213 updater tests pass, 75/75 affected existing UI/governance tests pass (Home, Settings, AppShell, router, onboarding, accessibility, fonts/reduced motion, micro-interactions, localization, phase10/phase11 closeout, release readiness), `flutter analyze` clean on all touched files, `dart format` clean. Translations intentionally deferred to U3-T3 (widget tests use a local English updater map). **Design follow-up (2026-12-31):** Human design review removed the APK size line from the update sheet and dropped `updater.size_label`; `formatApkSize` and its test were removed, sheet tests assert no size row, and the key count is now 30.

#### U3-T3 — Localization EN/FA + harness

- **Status:** Ready for Human Review
- **Depends On:** U3-T2
- **Objective:** All new strings exist in `en.json`, `fa.json`, and `localization_test_harness.dart` with exact parity.
- **Scope:** Included: `apps/mobile/assets/translations/en.json`, `fa.json`, `apps/mobile/test/localization_test_harness.dart`. Excluded: code.
- **Acceptance Criteria:**
  - [x] All `updater.*` keys in §3.8 present in both locales; Persian translations are natural and RTL-safe.
  - [x] `localization_test.dart` and `phase11_ui_ux_closeout_test.dart` pass.
- **Notes for Agent:** Include the two extra U2-T4 failure keys (`updater.check_failed`, `updater.offline`) in addition to the §3.8 list.
- **Implementation note (2026-12-30, U3-T3; updated 2026-12-31):** Added all 29 §3.8 `updater.*` keys plus `updater.check_failed` and `updater.offline` (now 30 total after the 2026-12-31 removal of `updater.size_label`) to `apps/mobile/assets/translations/en.json`, `apps/mobile/assets/translations/fa.json`, and `testEnglishTranslations()` in `apps/mobile/test/localization_test_harness.dart` with exact key/placeholder parity (`{version}`, `{percent}`); Persian copy uses natural RTL-safe phrasing including the roadmap VPN hint text and the developer-verification/Advanced Protection explanations. Updated the updater widget test support to load the real harness English map instead of a local duplicate and aligned assertions with the shipped copy; added `updater.` to the Settings raw-key-leak guard and a `localization_test.dart` test asserting all 30 keys exist and are non-empty in EN/FA/harness with placeholder preservation. Verified: `flutter test test/localization_test.dart test/phase11_ui_ux_closeout_test.dart test/p11_t4_settings_screen_test.dart` 21/21 pass, 213/213 updater tests pass, `flutter analyze` and `dart format` clean.

### Phase U4 — Verification, docs, merge

#### U4-T1 — Adversarial security tests, physical device E2E, release-build check

- **Status:** Blocked
- **Depends On:** U3-T2, U3-T3, U1-T2
- **Objective:** Prove the full update path, failure paths, and recovery on the physical device and a release build.
- **Preconditions (human actions):**
  - Create a test repo `Ajorvpn/brick-updater-test` (public, same layout) and copy the four release-signing secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) into it so CI builds are signed with the same production key.
  - Build the E2E app with `--dart-define=BRICK_UPDATER_REPO=Ajorvpn/brick-updater-test` so its manifest URLs and asset allowlist point at the test repo.
  - The production keystore is not on this machine; local release-signed builds are impossible without it — use CI-built artifacts from the test repo (or the maintainer supplies the keystore).
- **Scope:** Included: device testing, adversarial test suite (can live in `apps/mobile/test/updater/`), any bug fixes needed. Excluded: new features.
- **Acceptance Criteria:**
  - [x] Adversarial suite (§3.5) passes: tampered manifest, malicious URL, wrong signer APK, wrong package APK, wrong version/downgrade APK, hash-mismatched file — none reaches install.
  - [ ] On `RZ8M53WPMPF`: install an older test build (same package + production key), release a newer stable test build in the test repo → check → banner → download → verify → permission prompt → system confirmation → app restarts with the new version.
  - [ ] Failure/recovery cases verified: hash mismatch rejected; wrong signer rejected (API 28+); unknown-sources denied then granted (observe whether activity/process restarts); system dialog dismissed → returns to retryable state; app process killed during/after install → next launch reconciles correctly (shows `readyToInstall` or `upToDate`, never loses the APK or re-downloads unnecessarily); offline/blocked manifest error; downgrade rejected.
  - [ ] `flutter build apk --release` passes and the release build performs the same flow (Invariant 26).
  - [ ] Evidence (commands, log lines, screenshots) recorded in the task report; no secrets/paths leaked.
- **Implementation note (2026-12-31, U4-T1 partial):** Added `apps/mobile/test/updater/updater_adversarial_suite_test.dart` (5 tests covering tampered schema/channel/hash/size manifests, http/other-host/path-traversal/encoded-traversal/query/fragment/userinfo asset URLs, wrong signer/package/version/hash/corrupt-archive native verification results, hash-mismatched download, and same/older/non-newer-versionCode manifests; every case asserts `installCalls == 0`, no APK/pending left behind, and no APK fetch where applicable). Verified: adversarial suite 5/5 pass; `flutter build apk --debug` passes; `flutter build apk --release --split-per-abi` fails fast with the expected "Release signing is not configured" guard because `apps/mobile/android/key.properties` is absent. Device verification on `RZ8M53WPMPF` (Samsung SM-A205F, Android 10 / API 29, arm64-v8a + armeabi-v7a + armeabi, 7.8 GB free, Google Play Protect enabled): the existing `dev.brickvpn.mobile` 0.4.2 (versionCode 5) is a pre-updater build signed with `d522ef76` (neither debug nor the pinned production cert) and lacks `REQUEST_INSTALL_PACKAGES`; it was left untouched. Plugin instrumentation passes 12/12 on API 29 via `adb install` + `am instrument` (Gradle `connectedDebugAndroidTest` could not resolve uncached UTP `android-test-plugin-host-additional-test-output:32.1.0` offline). Device capability matrix verified: `getAppVersion`/`getSupportedAbis`/`getFreeStorageBytes`; `canRequestPackageInstalls()` false by default and true after `appops set dev.brickvpn.updater.test REQUEST_INSTALL_PACKAGES allow`; `openInstallPermissionSettings()` opens Samsung `Settings$ManageAppExternalSourcesActivity`; `verifyApk` reports `signerCheckSupported=true` and reaches `signer_mismatch` on a higher-version debug-signed probe APK; real `installApk` returns `PENDING_USER_ACTION/-1`, launches the `com.google.android.packageinstaller` confirmation ("Do you want to install an update..."), Cancel yields `CANCELLED/3`, and Install self-updates the test app (probe versionCode 0 -> 1) with the expected process death. First unknown sideload showed Google Play Protect "App scan recommended" (system-level: Scan app, More details -> Install without scanning, or Don't install app); the app simply awaits the final installer status. Calling `installApk` without permission showed the system blocked-permission dialog whose Cancel sends no final status; added a native `canRequestPackageInstalls()` fast-fail guard (`FAILED/0` before session creation) plus a device test, and re-verified 12/12 pass and the allowed-permission cancel flow. Not run: full app E2E with `Ajorvpn/brick-updater-test` + release-signed artifacts (preconditions unchanged), release-signed build, and actual Brick VPN failure/recovery/process-death UI evidence; these remain human preconditions before U4-T1 can move to Ready for Human Review.

#### U4-T2 — Docs, full validation, PR to `master`

- **Status:** Blocked
- **Depends On:** U4-T1, U0-T4
- **Objective:** All repo docs updated and the feature branch is ready for review as one PR.
- **Scope:** Included: `AI_ROLES/ROADMAP.md` (link/section for the updater tasks), `AI_ROLES/PROJECT_STATE.md`, `AI_ROLES/ARCHITECTURE.md` (new updater architecture section: manifest, plugin, installer, verification, recovery, Developer Verification note), this file, PR description. Excluded: unrelated docs.
- **Acceptance Criteria:**
  - [x] `melos run format --no-select`, `melos run analyze --no-select`, `melos run test --no-select` all pass (with `~/.local/flutter/bin` on `PATH`).
  - [x] Docs updated; `master` history untouched; branch pushed.
  - [ ] PR opened from `feat/in-app-updater` to `master` with the DEFINITION_OF_DONE final report; human review and merge requested.
- **Implementation note (2026-12-31, U4-T2 partial):** Updated `AI_ROLES/ARCHITECTURE.md` with Phase U sections 14.1–14.6 (manifest/distribution, data layer/storage, native plugin/verifier/installer, state machine/persistence/recovery, UI/localization/verification, Developer Verification/Advanced Protection), `docs/privacy-policy.md` with the `REQUEST_INSTALL_PACKAGES` disclosure, updater network/metadata disclosures, and effective date, `apps/mobile/test/store_listing_assets_test.dart` to assert the 8th permission, and `AI_ROLES/ROADMAP.md` Phase U status. Verified: `melos run format --no-select` PASS, `melos run analyze --no-select` PASS, `melos run test --no-select` PASS (784 mobile tests including 217 updater tests, plus all other workspace packages); store/privacy/Play-compliance/supply-chain/release-readiness tests PASS. Branch `feat/in-app-updater` pushed (head includes U4 commits); `master` untouched. PR publication blocked: Capy's GitHub App is not installed on `Ajorvpn/brick` (`pr_create` refused) and this device has no authenticated `gh` CLI or GitHub token. The DEFINITION_OF_DONE final report is ready for the PR body; human must install the app/authenticate gh or open the PR from `feat/in-app-updater` to `master`. **Design follow-up (2026-12-31):** Human design review removed the APK size row from the update sheet and dropped `updater.size_label` (30 `updater.*` keys; `formatApkSize` and its test removed); re-ran `melos run format --no-select` PASS, `melos run analyze --no-select` PASS, `melos run test --no-select` PASS (784 mobile tests including 217 updater tests).

---

## 5. Pre-flight checklist (before U0-T0)

- [ ] `export PATH="$HOME/.local/flutter/bin:$PATH"`; `flutter --version` matches 3.47.4 / Dart 3.13.3.
- [ ] Branch `feat/in-app-updater` is checked out, clean, and up to date with `origin/master` (merged `d4154c7`; re-merge if master moved).
- [ ] `adb devices` shows `RZ8M53WPMPF` (for U4-T1; not needed for U0–U3).
- [ ] Baseline `melos bootstrap` + `melos run analyze --no-select` run once before editing (activate melos once if missing: `dart pub global activate melos 8.7.0`).
- [ ] Confirm `updates` branch does not exist yet (`git ls-remote origin updates`).
- [ ] Test repo `Ajorvpn/brick-updater-test` + signing secrets prepared before U4-T1 (human).
- [ ] Next version decided: `0.4.3+6` (first clean stable release after the feature merges).

---

## 6. Verification matrix

| Layer | What | Where |
|---|---|---|
| Pure unit | semver, manifest parse (hostile inputs, all-four-assets), ABI selection (universal downgrade trap), URL validation, hash mismatch, downloader caps/timeouts/cancel, cache read/write/corrupt | `apps/mobile/test/updater/` |
| Adversarial | tampered manifest / malicious URL / wrong signer / wrong package / downgrade / hash mismatch never reach install | `apps/mobile/test/updater/` |
| Plugin Dart | Pigeon wrapper against fake host API | `packages/app_updater_android/test/` |
| Kotlin JVM | receiver status-code + reason-extra mapping, version helpers | `packages/app_updater_android/android/src/test/` |
| Widget | Settings row states, banner, sheet, progress, permission flow, recovery states, localization | `apps/mobile/test/updater/` + updated `p11_t4_settings_screen_test.dart` |
| Release | `release.yml` guard + manifest generation + rollback guard + `updates` push | CI dry-run / manual tag in test repo |
| Device | full update flow + failure paths + process-death recovery | SM-A205F (`RZ8M53WPMPF`) |
| Regression | existing security/manifest/proguard/localization/release-readiness tests | `melos run test --no-select` |

---

## 7. Risks, limits, and deferred work

- **Android Developer Verification (2027):** OS-level; per Google FAQ, checks do not run on devices physically in comprehensively sanctioned countries (Iran) and Iran-based developers cannot complete verification. Users outside Iran may need Android's "advanced flow" (one-time setup) or ADB once enforcement reaches their region; the updater surfaces a dedicated `developerVerificationFailed` message explaining this. No console account in v1; revisit if distribution to non-Iran regions becomes important.
- **Android 16 Advanced Protection Mode (AAPM):** if a user enables AAPM, sideloaded apps (including self-updates of apps originally installed from unknown sources) are blocked by the OS. v1 detects `STATUS_FAILURE_BLOCKED` and shows a dedicated message; it does not request `QUERY_ADVANCED_PROTECTION_MODE`.
- **GitHub availability in Iran:** release assets redirect to `release-assets.githubusercontent.com`, which may be blocked or slow. v1 shows a clear error, Retry, and an "open release page" fallback (browser) plus the VPN hint; no paid mirror.
- **jsDelivr branch cache:** up to 12 h; fallback only (raw is primary, may cache ~5 min). A manual purge via jsDelivr's tool is possible if a hotfix ever needs it.
- **No resume in v1:** partial `.part` is deleted on failure/startup; user retries. Revisit later with single-range + `If-Range` if needed.
- **API 24–27:** no in-app signer pinning (v2/v3-only APKs); OS installer still enforces signer match; hash/package/version checks still run.
- **No system notification / no forced update / no beta channel** in v1 (explicit human decisions; can be added later without schema breakage via `schema` bump).
- **Desktop/iOS updaters** are out of scope (see `ROADMAP.md` P12-T6 for Windows).

---

## 8. Merge and release checklist

1. All U0–U4 tasks `Ready for Human Review`; CI green on `feat/in-app-updater`.
2. Human reviews and merges the PR into `master` (no direct commits to `master` before this; per `PROJECT_STATE.md` git rule the human performs the merge).
3. After merge: bump version (`0.4.3+6`), human tags `v0.4.3` and pushes the tag → `release.yml` builds, verifies, publishes the stable release + `update.json` + `updates` branch.
4. Verify the three manifest URLs resolve and the app on an older build offers `0.4.3`.
5. Tag `v0.4.4` (or next) to verify a real in-app update end to end.

---

## 9. Sources verified (2026-12-29)

- **Android `PackageInstaller` / `SessionParams` / status extras** — developer.android.com/reference/android/content/pm/PackageInstaller and `.../PackageInstaller.SessionParams` (`USER_ACTION_REQUIRED` / `USER_ACTION_NOT_REQUIRED` conditions incl. `UPDATE_PACKAGES_WITHOUT_USER_ACTION`, `STATUS_PENDING_USER_ACTION` "launch immediately if the user is actively using your app", `setPackageSource` API 33+, `EXTRA_DEVELOPER_VERIFICATION_FAILURE_REASON` API 36.1, `STATUS_FAILURE_BLOCKED`).
- **`canRequestPackageInstalls()` (API 26+) and `ACTION_MANAGE_UNKNOWN_APP_SOURCES`** — Android Developers Blog "Making it safer to get apps on Android O" (2017-08-22) and PackageManager reference.
- **PackageManager archive signing APIs** — `GET_SIGNING_CERTIFICATES` (API 28+) / `GET_SIGNATURES` (deprecated), `SigningInfo.getApkContentsSigners()`, Issue Tracker 243324820 (Android 13 `getPackageArchiveInfo` needs both flags).
- **Signal Android `ApkUpdateInstaller.kt` / `ApkUpdatePackageInstallerReceiver.kt`** (main branch) — reference pattern for `PackageInstaller` session, `STATUS_PENDING_USER_ACTION` → `EXTRA_INTENT`, `FLAG_MUTABLE | FLAG_UPDATE_CURRENT`; note we deliberately use `USER_ACTION_REQUIRED` instead of Signal's `USER_ACTION_NOT_REQUIRED`.
- **Android 16 Advanced Protection Mode** — developer.android.com/privacy-and-security/advanced-protection-mode and support.google.com/android/answer/16339980 ("block the installation of apps from unknown sources and block updates for apps originally installed from unknown sources").
- **Android Developer Verification** — developer.android.com/developer-verification, FAQ (`guides/faq`: sanctioned-country exemption; limited → full migration statement), blog post "Expanding Android developer verification in 2027" (2026-11-19: global rollout begins January 2027, gradual expansion to all installation sources), Android Developer Console help pages.
- **Pigeon** — flutter/packages pigeon README and pub.dev changelog (28.0.0: `@async` generates Kotlin `suspend`; 29.0.6 pinned in repo; latest 31.1.0).
- **Flutter split-per-ABI version codes** — docs.flutter.dev/deployment/android (`ABI_VERSION * 1000 + versionCode`; ABI offsets 1/2/4 for armeabi-v7a/arm64-v8a/x86_64) and Flutter Gradle plugin release notes (2026-12-07).
- **Dart packages** — pub.dev/packages/crypto (3.0.8, dart.dev, BSD-3) and pub.dev/packages/convert (3.1.2, dart.dev, BSD-3); `path_provider` already declared in `apps/mobile/pubspec.yaml` (`^2.1.2`, locked 2.1.6).
- **GitHub** — docs.github.com "Linking to releases" (`/releases/latest/download/<asset>`), "GITHUB_TOKEN" concept ("events triggered by the GITHUB_TOKEN will not create a new workflow run"), GitHub API release-asset redirect notes (`release-assets.githubusercontent.com`, single-range 206, multi-range rejected).
- **jsDelivr** — jsdelivr.com/documentation (GitHub branch refs cached 12 hours; purge tool available).
- **Action versions** — `softprops/action-gh-release` latest v3.1.1 (2026-12-25); repo pins `@v2` (kept intentionally in this feature).
- **Repo governance** — `AI_ROLES/PROJECT_STATE.md` lines 10–16 (git write prohibition), `AI_ROLES/CODING_STANDARDS.md`, `AI_ROLES/DEFINITION_OF_DONE.md`.

No new paid service, account, or dependency outside dart.dev/flutter.dev packages is required by this plan.

---

## 10. Multi-agent review triage (2026-12-29)

Reviews from ChatGPT, Qwen, Claude, and Gemini were checked against the repo and official docs. Accepted and applied above:

| Review point | Verdict | Where applied |
|---|---|---|
| Use explicit `USER_ACTION_REQUIRED` instead of `USER_ACTION_NOT_REQUIRED` | Accepted — docs confirm silent install also needs `UPDATE_PACKAGES_WITHOUT_USER_ACTION`; explicit `USER_ACTION_REQUIRED` is unambiguous | §2, §3.3, U1-T2 |
| Universal APK `versionCode` downgrade trap | Accepted — universal base build is lower than installed split (`6` vs `2006`); never fall back to universal for split installs | §3.2, U2-T1, U2-T4 |
| Recover install state after process death | Accepted — startup reconciliation from installed version + cached manifest + `PendingUpdate` | §3.4, U2-T2, U2-T3, U2-T4, U4-T1 |
| Cleanup must not delete active/ready APK; serialize operations | Accepted — operation queue/mutex + path tracking | §3.4, U2-T4 |
| Define `InstallResult` / `InstallOutcome` in Pigeon | Accepted | §3.3, U1-T1 |
| Separate `awaitingPermission` from system confirmation (`awaitingUserConfirmation`) | Accepted | §3.4, U3-T2 |
| Adversarial security test suite | Accepted — mandatory tests for tampered manifest/URL/signer/package/version/hash | §3.5, U4-T1 |
| Cache manifest; write `lastCheckAt` only on success; banner survives restart | Accepted (Claude) | §3.4, U2-T2, U2-T4, U3-T2 |
| Downloaded APK must survive restart and be reconstructed as `readyToInstall` | Accepted (Claude) | §3.4, U2-T4 |
| E2E needs a test repo because the parser restricts URLs to the production repo | Accepted — `BRICK_UPDATER_REPO` compile-time override + `Ajorvpn/brick-updater-test` with same signing key | §3.1, U2-T1, U4-T1 |
| Release checkout shallow (`git log` needs `fetch-depth: 0`); re-run rollback guard; concurrency | Accepted | §3.9, U0-T1, U0-T3 |
| Plugin `compileSdk 36` vs API 36.1 constant | Accepted — plugin uses `compileSdk 37` like the app | §3.3, U1-T1 |
| Free-space headroom must cover PackageInstaller staging copy | Accepted — `2 * size + 64 MiB` | §3.6, U2-T2 |
| `getPackageArchiveInfo` null must be a hard failure | Accepted | §3.3, U1-T2 |
| API 33+ requires `GET_SIGNING_CERTIFICATES or GET_SIGNATURES`; `longVersionCode`; fixed `update.json` filename; orphan-branch commands; branch-protection caveat | Accepted (Qwen/Gemini) | §2, §3.1, §3.3, §3.9, U0-T2, U1-T2 |
| Git write prohibition in `PROJECT_STATE.md`; update `PROJECT_STATE`/`ROADMAP` per task; record P8-T4 amendment; branch was 10 commits behind; `_appVersion` now line 20 | Accepted (Claude) — branch merged with `d4154c7`; governance rules updated | §0, §2, U0-T0, U3-T1 |
| Users outside Iran may need advanced flow / ADB after 2027; explain in error message | Accepted | §1, §3.7, §7 |
| Hardcoded-version audit across the repo | Accepted (maintainer) — full table in §2, fixed by U0-T0 / U0-T4 / U3-T1 | §2, U0-T0, U0-T4, U3-T1 |
| `USER_ACTION_NOT_REQUIRED` described as "logically incorrect" | Partially — without `UPDATE_PACKAGES_WITHOUT_USER_ACTION` user action is still required; we still switch to `USER_ACTION_REQUIRED` for clarity | §2, §3.3 |
| `_appVersion` was at line 15 | Corrected — after merging `d4154c7` it is line 20 (usages 318, 778, 1924) | §2, U3-T1 |
