// SPDX-License-Identifier: GPL-3.0-or-later

/// Compile-time and network-policy configuration for the in-app updater.
///
/// This file is pure Dart: no Flutter, no `dart:io`, no I/O. Every URL the
/// updater may contact is derived from the compile-time repository below and
/// validated against the fixed host allowlist.
library;

/// Build-time environment key for the updater repository override.
const String kUpdaterRepoEnvironmentKey = 'BRICK_UPDATER_REPO';

/// Default repository that publishes the updater manifest and release APKs.
const String kDefaultUpdaterRepo = 'Ajorvpn/brick';

/// Repository used to derive manifest URLs and validate asset URLs.
///
/// Overridable only at build time via
/// `--dart-define=BRICK_UPDATER_REPO=Ajorvpn/brick-updater-test` for E2E
/// testing; it is never runtime-configurable.
const String kUpdaterRepo = String.fromEnvironment(
  kUpdaterRepoEnvironmentKey,
  defaultValue: kDefaultUpdaterRepo,
);

/// Directory under app support storage that holds updater cache/APKs.
const String kUpdaterUpdatesDirectoryName = 'updates';

/// Filename of the update manifest on the `updates` branch and releases.
const String kUpdaterManifestFileName = 'update.json';

/// Application package name verified inside the downloaded APK.
const String kUpdaterPackageName = 'dev.brickvpn.mobile';

/// Pinned SHA-256 fingerprint of the production signing certificate.
///
/// Must match `docs/verifying-releases.md`, the release workflow, and the
/// native plugin's constant.
const String kUpdaterSignerSha256 =
    '563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b';

/// Version-agnostic User-Agent sent with updater requests.
const String kUpdaterUserAgent = 'BrickVPN';

/// Deadline for one manifest mirror attempt, covering redirects and body.
const Duration kUpdateManifestFetchTimeout = Duration(seconds: 10);

/// Maximum redirect hops followed for a manifest or APK request.
const int kUpdaterMaxRedirects = 3;

/// Maximum manifest body accepted from a mirror (64 KiB).
const int kUpdateManifestMaxBytes = 64 * 1024;

/// Maximum release-notes payload retained from a manifest (8 KiB UTF-8).
const int kUpdateNotesMaxBytes = 8 * 1024;

/// Maximum APK size accepted from a manifest (400 MiB).
const int kUpdateAssetMaxBytes = 400 * 1024 * 1024;

/// Maximum Android `versionCode` (Google Play / PackageManager limit).
const int kMaxAndroidVersionCode = 2100000000;

/// Maximum length of a `Location` header followed during redirects.
const int kUpdaterMaxRedirectLocationLength = 4096;

/// Chunk size used for streaming APK writes and incremental hashing.
const int kApkDownloadChunkBytes = 64 * 1024;

/// Extra headroom required for PackageInstaller's staged copy and filesystem
/// metadata: free space must be at least `2 * asset.size + 64 MiB`.
const int kApkDownloadFreeSpaceHeadroomBytes = 64 * 1024 * 1024;

/// Minimum interval between progress callbacks (at most 4 per second).
const Duration kUpdaterProgressMinInterval = Duration(milliseconds: 250);

/// Maximum silence tolerated while receiving APK body bytes before failing.
const Duration kApkDownloadStallTimeout = Duration(seconds: 30);

/// Hosts the updater may contact directly or through a redirect.
const Set<String> kUpdaterAllowedHosts = <String>{
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
  'raw.githubusercontent.com',
  'cdn.jsdelivr.net',
};

/// Asset key for 64-bit ARM devices.
const String kUpdateAssetArm64V8a = 'arm64-v8a';

/// Asset key for 32-bit ARM devices.
const String kUpdateAssetArmeabiV7a = 'armeabi-v7a';

/// Asset key for 64-bit x86 devices.
const String kUpdateAssetX86_64 = 'x86_64';

/// Asset key for the universal APK.
const String kUpdateAssetUniversal = 'universal';

/// All asset keys a schema-v1 manifest must provide, in canonical order.
const List<String> kUpdateAssetKeys = <String>[
  kUpdateAssetArm64V8a,
  kUpdateAssetArmeabiV7a,
  kUpdateAssetX86_64,
  kUpdateAssetUniversal,
];

final RegExp _repoOwnerPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}$');
final RegExp _repoNamePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$');
final RegExp _assetPathSegmentPattern = RegExp(r'^[A-Za-z0-9._~+-]+$');

/// Whether [repo] is a safe `owner/name` GitHub repository identifier.
///
/// The value is compiled into the app, but validating it keeps a malformed
/// `--dart-define` from injecting path segments or query syntax into URLs.
bool isValidUpdaterRepo(String repo) {
  final parts = repo.split('/');
  if (parts.length != 2) return false;
  final owner = parts[0];
  final name = parts[1];
  if (!_repoOwnerPattern.hasMatch(owner)) return false;
  if (!_repoNamePattern.hasMatch(name)) return false;
  if (name == '.' || name == '..' || name.contains('..')) return false;
  return true;
}

/// Ordered manifest URLs derived from [repo].
///
/// Returns an empty list when [repo] is invalid so callers fail closed rather
/// than contacting an unintended host.
List<Uri> resolveUpdaterManifestUrls({String repo = kUpdaterRepo}) {
  if (!isValidUpdaterRepo(repo)) return const <Uri>[];
  final parts = repo.split('/');
  final owner = parts[0];
  final name = parts[1];
  return List<Uri>.unmodifiable(<Uri>[
    Uri(
      scheme: 'https',
      host: 'raw.githubusercontent.com',
      pathSegments: <String>[owner, name, 'updates', kUpdaterManifestFileName],
    ),
    Uri(
      scheme: 'https',
      host: 'cdn.jsdelivr.net',
      pathSegments: <String>[
        'gh',
        owner,
        '$name@updates',
        kUpdaterManifestFileName,
      ],
    ),
    Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: <String>[
        owner,
        name,
        'releases',
        'latest',
        'download',
        kUpdaterManifestFileName,
      ],
    ),
  ]);
}

/// Whether [uri] is an allowed HTTPS hop for updater traffic.
///
/// Redirects may carry a query string (GitHub release downloads redirect to
/// signed `objects.githubusercontent.com` / `release-assets.githubusercontent.com`
/// URLs), but never userinfo, a non-default port, a fragment, or a host
/// outside [kUpdaterAllowedHosts].
bool isAllowedUpdaterHopUrl(Uri uri) {
  if (uri.scheme.toLowerCase() != 'https') return false;
  if (!uri.hasAuthority) return false;
  final host = uri.host.toLowerCase();
  if (!kUpdaterAllowedHosts.contains(host)) return false;
  if (uri.hasPort && uri.port != 443) return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.hasFragment) return false;
  if (uri.path.isEmpty || !uri.path.startsWith('/')) return false;
  if (_containsControl(uri.path) || _containsControl(uri.query)) return false;
  return true;
}

/// Whether [uri] is an allowed initial APK download URL for [repo].
///
/// Initial asset URLs must be plain `https://github.com/<repo>/releases/download/...`
/// URLs with no query, fragment, userinfo, or non-default port. Redirect hops
/// are validated separately by [isAllowedUpdaterHopUrl].
bool isAllowedAssetUrl(Uri uri, {String repo = kUpdaterRepo}) {
  if (!isValidUpdaterRepo(repo)) return false;
  if (!isAllowedUpdaterHopUrl(uri)) return false;
  if (uri.host.toLowerCase() != 'github.com') return false;
  if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) return false;
  if (uri.hasPort && uri.port != 443) return false;

  final repoParts = repo.split('/');
  final expectedPrefix = '/$repo/releases/download/';
  if (!uri.path.startsWith(expectedPrefix)) return false;
  final segments = uri.pathSegments;
  // owner, repo, releases, download, <tag>, <filename> (tags may add segments)
  if (segments.length < 6) return false;
  if (segments[0] != repoParts[0] ||
      segments[1] != repoParts[1] ||
      segments[2] != 'releases' ||
      segments[3] != 'download') {
    return false;
  }
  for (final segment in segments.skip(4)) {
    if (segment.isEmpty || segment == '.' || segment == '..') return false;
    if (segment.contains('/') || segment.contains(r'\')) return false;
    if (!_assetPathSegmentPattern.hasMatch(segment)) return false;
  }
  return true;
}

/// Resolves a redirect [location] against [current], enforcing the hop policy.
///
/// Returns `null` for a missing, oversized, malformed, or disallowed redirect.
Uri? resolveAllowedUpdaterRedirect(Uri current, String? location) {
  if (location == null || location.isEmpty) return null;
  if (location.length > kUpdaterMaxRedirectLocationLength) return null;
  if (_containsControl(location)) return null;
  final Uri next;
  try {
    next = current.resolve(location);
  } on FormatException {
    return null;
  }
  if (!isAllowedUpdaterHopUrl(next)) return null;
  return next;
}

bool _containsControl(String value) {
  for (final rune in value.runes) {
    if (rune < 0x20 || rune == 0x7f) return true;
  }
  return false;
}
