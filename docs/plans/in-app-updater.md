# In-App Updater — Design & Delivery Plan

**Status:** Draft (developed on `feat/in-app-updater`; `master` stays untouched until the PR)
**Scope:** Android direct-APK distribution via GitHub Releases only. No Google Play, no beta channel, no paid mirror/CDN.
**Related:** `AI_ROLES/SECURITY.md` §8 (Build & Release Integrity), `AI_ROLES/ARCHITECTURE.md` §3.5 (Pigeon-only platform channels), `AI_ROLES/CODING_STANDARDS.md` §9 (dependency hygiene).

---

## 1. Goals

1. The app checks for a newer **stable** release without blocking startup.
2. The user is notified in-app and decides whether to download (no automatic downloads).
3. The APK for the device ABI is downloaded to app-private storage, verified, and installed through Android's `PackageInstaller`.
4. Nothing lands on `master` until the feature branch is complete and reviewed through a PR.

## 2. Non-goals (v1)

- Auto-download, background download service, WorkManager, delta updates, resumable downloads.
- Beta / prerelease channel, staged rollout, forced update.
- Google Play in-app updates, iOS/desktop updaters, custom CDN/mirror.

---

## 3. Key decisions

### D1 — Update metadata: static `update.json` manifest (no GitHub API)

The release workflow generates `update.json` (schema v1) and:

- attaches it to the GitHub Release as an asset, and
- pushes it to a dedicated orphan branch `updates`.

The app tries, in order:

1. `https://raw.githubusercontent.com/Ajorvpn/brick/updates/update.json`
2. `https://cdn.jsdelivr.net/gh/Ajorvpn/brick@updates/update.json`
3. `https://github.com/Ajorvpn/brick/releases/latest/download/update.json`

Why not the GitHub Releases API: 60 req/h per IP rate limit, `/releases/latest` excludes prereleases (404 today), no checksums in the listing, and a larger response. The static manifest is ~2 KB, carries `sha256` + size per asset, and jsDelivr gives a free mirror (branch cache up to 12 h, so raw is primary). No new GitHub secret is needed: `release.yml` already has `permissions: contents: write`.

Manifest shape:

```json
{
  "schema": 1,
  "channel": "stable",
  "version": "0.4.3",
  "build": 6,
  "tag": "v0.4.3",
  "published_at": "2026-12-30T00:00:00Z",
  "notes": "Release notes text",
  "min_supported_version": "0.4.0",
  "assets": {
    "arm64-v8a":   { "url": "https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-arm64-v8a-release.apk",   "size": 82000000, "sha256": "…" },
    "armeabi-v7a": { "url": "…/app-armeabi-v7a-release.apk", "size": 76000000, "sha256": "…" },
    "x86_64":      { "url": "…/app-x86_64-release.apk",      "size": 87000000, "sha256": "…" },
    "universal":   { "url": "…/app-release.apk",             "size": 239000000, "sha256": "…" }
  }
}
```

### D2 — Stable only, tag must match pubspec

`release.yml`:

- rejects tags that do not match `^v[0-9]+\.[0-9]+\.[0-9]+$`,
- rejects tags whose `X.Y.Z` does not equal `apps/mobile/pubspec.yaml` `version:` (before `+`),
- creates the release with `prerelease: false`,
- generates `update.json` only from that stable release.

`v0.4.2` (test prerelease) is left as-is; the first clean stable release is `v0.4.3`.

### D3 — Version comparison: semver, never raw split versionCode

Flutter split APKs offset `versionCode` per ABI (`armeabi-v7a` 1xxx, `arm64-v8a` 2xxx, `x86_64` 3xxx, universal = build number), so `versionCode` must not be compared across artifacts. Compare manifest `version` (semver) with the installed `versionName`; the system installer independently rejects downgrades. `build` is informational.

### D4 — Native bridge: new Pigeon plugin package `packages/app_updater_android`

Follows the `vpn_engine_android` pattern (Pigeon 29.0.6, AGP 9.1.0, Kotlin 2.4.0, committed generated code, no hand-written MethodChannels). Namespace `dev.brickvpn.updater`.

Pigeon API (draft):

- `getAppVersion()` → installed `versionName`, `versionCode`
- `getSupportedAbis()` → ordered `Build.SUPPORTED_ABIS`
- `getFreeStorageBytes()` → free bytes on the app files volume (`StatFs`)
- `canRequestPackageInstalls()` → `PackageManager.canRequestPackageInstalls()` (API 26+; `true` below)
- `openInstallPermissionSettings()` → `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` (API 26+) or security settings (API 24–25)
- `verifyApk(path, expectedSha256, expectedPackage, expectedVersionName)` → checks hash, package name, version, and (API 28+) signer certificate pinned to `563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b`
- `installApk(path)` → `PackageInstaller` session (see D6)

Why no `package_info_plus`: one small native plugin already needed; avoids a new third-party dependency; reads the real OS-installed version.

### D5 — Install via `PackageInstaller`, not `ACTION_VIEW` + FileProvider

- `PackageInstaller.SessionParams(MODE_FULL_INSTALL)` + `setAppPackageName(context.packageName)`.
- Stream the verified APK file into `session.openWrite(...)` on a **background thread** (never the main thread).
- On API 31+: `setRequireUserAction(USER_ACTION_NOT_REQUIRED)` so the system shows its confirmation dialog immediately instead of a notification (same approach as Signal Android).
- Commit with a `PendingIntent.getBroadcast` (`FLAG_MUTABLE | FLAG_UPDATE_CURRENT` on API 31+) to a manifest-declared, `exported="false"` receiver in the plugin.
- On `STATUS_PENDING_USER_ACTION`, launch the provided `EXTRA_INTENT` (add `FLAG_ACTIVITY_NEW_TASK`) from the foreground flow; report `STATUS_SUCCESS` / failure codes back to Dart.
- **Do not** declare `UPDATE_PACKAGES_WITHOUT_USER_ACTION` — the user must confirm every install.
- No `FileProvider` needed (bytes go straight into the installer session), so no shared-storage URI surface.
- Manifest change in the app: only `android.permission.REQUEST_INSTALL_PACKAGES` (normal permission; user grants "Install unknown apps" once via system settings). Update the allowlist in `supply_chain_and_manifest_security_test.dart` deliberately; keep `INSTALL_PACKAGES` prohibited.

### D6 — Security model

- Manifest and APK fetched over HTTPS only, re-checking HTTPS on every redirect hop, bounded redirects, whole-request timeouts, and byte caps (same hardened rules as `SubscriptionFetcher`).
- SHA-256 of the APK is computed incrementally while streaming to disk and compared with the manifest; mismatch deletes the file and fails.
- Signer pinning: on API 28+, `getPackageArchiveInfo(path, GET_SIGNING_CERTIFICATES | GET_SIGNATURES)` (the `| GET_SIGNATURES` works around the Android 13 bug where `signingInfo` is null) → require exactly one signer whose certificate SHA-256 equals the pinned production fingerprint; also require `packageName == dev.brickvpn.mobile` and `versionName == manifest.version`.
- API 24–27 limitation: the APKs are signed v2/v3 only (`enableV1Signing = false`), and `getPackageArchiveInfo` on those releases only reads v1 (JAR) signatures, so in-app signer pinning is not available there. The OS installer still verifies the v2/v3 signer against the installed app's certificate and rejects mismatches; SHA-256/package/version checks still run in-app.
- No device identifiers, no telemetry, no query parameters: one plain `GET` for the manifest, one for the APK. Never log download URLs (signed query strings) or file contents.
- Free-space check before download (`StatFs`); abort if `< asset.size + headroom`.
- File lives only in app-private storage (`updates/` under application support dir); deleted after install or on startup cleanup when stale; never written to shared storage.

### D7 — Performance

- Check is triggered post-frame from `AppShell` (same place as directory sync), never in `AppBootstrap.init`; 10 s timeout; single-flight; throttled to once per 24 h; skipped when offline; manual force-check in Settings.
- Download is fully streaming (64 KB chunks → `IOSink`, `crypto` chunked SHA-256, no full-file buffering — `SubscriptionFetcher` buffers the whole body and must not be used for the APK). Progress notifications throttled to ~4/s so the UI does not rebuild per chunk.
- Native verify/copy/install run off the main thread; the Dart side only awaits a Pigeon async result.
- No resume in v1: GitHub supports single-range requests but proxies may strip `Range` and a naive append corrupts the file; on failure the partial file is deleted and the user can retry. Revisit later.
- If the app process dies mid-download, the partial file is removed at next startup.

### D8 — UX (v1)

- Settings → About: real installed version (replaces hardcoded `0.4.0`), plus a "Check for updates" row showing state (checking / up to date / update available / downloading / ready to install / error).
- When a newer stable version exists: an in-app banner/card + a badge on the Settings row. No system notification in v1.
- Update sheet/dialog: new version, release notes, size, ABI; actions **Download**, **Later**, **Skip this version**.
- Download: progress + cancel; on completion verify → **Install** button.
- If "Install unknown apps" is not granted: open the system settings page and re-check on app resume.
- If VPN is disconnected: a short non-blocking hint recommending VPN on for a more reliable download.
- After the system installer finishes, Android restarts the app; next launch cleans up and shows the new version.

### D9 — Version display fix

Remove `const String _appVersion = '0.4.0'` from `settings_screen.dart`; read version through an injectable provider backed by the native `getAppVersion()`. Update `p11_t4_settings_screen_test.dart` and the localization harness accordingly.

### D10 — Localization and docs

Every new string in `en.json` + `fa.json` and the mirrored `localization_test_harness.dart`. Update `AI_ROLES/ROADMAP.md`, `PROJECT_STATE.md`, and `ARCHITECTURE.md` on the branch.

---

## 4. Release pipeline changes (Phase 0)

`.github/workflows/release.yml`:

1. Guard step: tag matches `^v[0-9]+\.[0-9]+\.[0-9]+$` and equals `apps/mobile/pubspec.yaml` `version` (without `+build`).
2. Existing build, signature verification, and `SHA256SUMS.txt` generation stay unchanged.
3. New step: generate `update.json` from `SHA256SUMS.txt`, pubspec version/build, tag, and release notes.
4. `softprops/action-gh-release@v2` with `prerelease: false`, adding `update.json` to `files`.
5. New step: commit `update.json` to the orphan `updates` branch and push with the workflow token.

No new secrets. CI (`ci.yml`) only runs on `master` pushes and PRs, so pushing `updates` does not trigger it.

---

## 5. Phases and commit plan (all on `feat/in-app-updater`)

| Phase | Content | Exit criteria |
|---|---|---|
| **P0** | Release pipeline: tag/version guard, `update.json` generator, `prerelease: false`, `updates` branch push; plan doc | Workflow YAML reviewed; generator script tested locally; no app code touched |
| **P1** | `packages/app_updater_android`: Pigeon schema + generated code, Kotlin implementation (version/ABI/storage/permission/verify/install), plugin manifest, unit tests where JVM-testable | `flutter analyze` clean; Pigeon codegen committed; plugin builds |
| **P2** | Dart domain/data in `apps/mobile/lib/features/updater/`: `UpdateManifest`/`UpdateAsset`, semver compare, ABI selection, hardened manifest fetcher, streaming downloader + SHA-256, preferences (`lastCheckedAt`, `skippedVersion`), controller state machine; unit tests | Unit tests cover parse/hostile input/hash mismatch/ABI/throttle/state transitions |
| **P3** | UI: Settings version + check row, banner, update sheet/dialog, download progress, install + permission flow, VPN hint; en/fa + harness; replace hardcoded version; widget tests | Widget tests pass; localization parity test passes |
| **P4** | Device E2E (old → new install), `melos run format/analyze/test`, docs (ROADMAP/PROJECT_STATE/ARCHITECTURE), PR to `master` | CI green; PR reviewed and merged |

Each phase is one or a few focused commits on the branch; `master` is only touched by the final PR.

---

## 6. Risks and external constraints

- **Android Developer Verification (2027):** once verification protections reach a region, unregistered apps on certified devices can only be installed or updated via ADB or the user-enabled "advanced flow"; `PackageInstaller` self-updates are not exempt. Mitigation: register the developer identity, package `dev.brickvpn.mobile`, and the production signing certificate in Android Developer Console — free "limited distribution" account (≤ 50 authorized devices) or a one-time $25 full-distribution account. Play publishing is not required. Not blocking v1 development, but needed before 2027.
- **GitHub download availability in Iran:** release assets redirect to `release-assets.githubusercontent.com`, which may be blocked or slow. v1 has no mirror; show a clear error, a Retry action, and an "open release page" fallback, plus the VPN hint.
- **jsDelivr branch cache:** up to 12 h; only a fallback behind raw.
- **API 24–27:** no in-app signer pinning (see D6); OS installer enforces signer match.

## 7. Verification checklist

- Unit: semver compare, manifest parsing (malformed/hostile payloads), ABI selection, SHA-256 mismatch, throttle, state machine, downloader caps/timeouts.
- Widget: real version display, update dialog states, permission flow, localization parity.
- Device: v0.4.3 → v0.4.4 in-app install; corrupted APK rejected; unknown-sources denied then granted; offline/blocked GitHub error path; downgrade rejected; VPN connected and disconnected hint.
- CI green on the PR; `master` history untouched until merge.
