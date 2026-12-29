// SPDX-License-Identifier: GPL-3.0-or-later
//
// Brick VPN - update.json manifest generator (schema v1).
//
// The release workflow runs this after building and checksumming the Android
// artifacts. The generated manifest is attached to the GitHub Release and
// pushed to the orphan `updates` branch, where the app reads it:
//   https://raw.githubusercontent.com/<repo>/updates/update.json
//   https://cdn.jsdelivr.net/gh/<repo>@updates/update.json
//   https://github.com/<repo>/releases/latest/download/update.json
//
// Usage:
//   dart run scripts/generate_update_manifest.dart \
//     --sums <SHA256SUMS.txt> \
//     --pubspec <apps/mobile/pubspec.yaml> \
//     --tag vX.Y.Z \
//     --notes-file <path> \
//     --published-at <ISO-8601 UTC> \
//     --base-url https://github.com/<owner>/<repo>/releases/download/vX.Y.Z \
//     --out update.json
//
// Self-test (also run in CI):
//   dart run scripts/generate_update_manifest.dart --self-test
//
// No third-party dependencies: dart:io + dart:convert only.

import 'dart:convert';
import 'dart:io';

/// Maximum UTF-8 byte length kept from the release notes.
const int maxNotesBytes = 8 * 1024;

/// Hard ceiling for a single release APK size (400 MiB).
const int maxAssetBytes = 400 * 1024 * 1024;

/// Manifest asset key -> release artifact filename.
///
/// All four entries are mandatory: the app's parser rejects a manifest that is
/// missing any of them, and the ABI selection rules depend on the full set.
const Map<String, String> requiredAssets = <String, String>{
  'arm64-v8a': 'app-arm64-v8a-release.apk',
  'armeabi-v7a': 'app-armeabi-v7a-release.apk',
  'x86_64': 'app-x86_64-release.apk',
  'universal': 'app-release.apk',
};

final RegExp _tagPattern = RegExp(r'^v([0-9]+)\.([0-9]+)\.([0-9]+)$');
final RegExp _pubspecVersionPattern = RegExp(
  r'^version:[ \t]*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)[ \t]*$',
  multiLine: true,
);
final RegExp _sumLinePattern = RegExp(r'^([0-9a-f]{64})[ \t]+\*?([^/\\]+)$');
final RegExp _publishedAtPattern = RegExp(
  r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$',
);

/// A validation failure with a message safe to print to stderr.
class ManifestException implements Exception {
  /// Creates a validation failure.
  const ManifestException(this.message);

  /// Human-readable reason (never contains a URL token or a secret).
  final String message;

  @override
  String toString() => message;
}

/// Parses `version: X.Y.Z+B` from the app pubspec.
({String version, int build}) parsePubspecVersion(String pubspecPath) {
  final file = File(pubspecPath);
  if (!file.existsSync()) {
    throw ManifestException('pubspec not found: $pubspecPath');
  }
  final match = _pubspecVersionPattern.firstMatch(file.readAsStringSync());
  if (match == null) {
    throw const ManifestException(
      'pubspec version must look like "version: X.Y.Z+B"',
    );
  }
  final build = int.tryParse(match.group(2)!);
  if (build == null || build <= 0) {
    throw const ManifestException('pubspec build number must be positive');
  }
  return (version: match.group(1)!, build: build);
}

/// Validates a stable tag `vX.Y.Z` and returns `X.Y.Z`.
String parseStableTag(String tag) {
  final match = _tagPattern.firstMatch(tag);
  if (match == null) {
    throw ManifestException('tag must be a stable vX.Y.Z tag (got "$tag")');
  }
  return '${match.group(1)}.${match.group(2)}.${match.group(3)}';
}

/// Parses a canonical `SHA256SUMS.txt` into filename -> lowercase hex hash.
Map<String, String> parseSums(String sumsPath) {
  final file = File(sumsPath);
  if (!file.existsSync()) {
    throw ManifestException('checksums file not found: $sumsPath');
  }
  final hashes = <String, String>{};
  var lineNumber = 0;
  for (final rawLine in file.readAsLinesSync()) {
    lineNumber++;
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _sumLinePattern.firstMatch(line);
    if (match == null) {
      throw ManifestException(
        'invalid SHA256SUMS line $lineNumber (expected "<64 hex>  <name>")',
      );
    }
    final name = match.group(2)!;
    if (hashes.containsKey(name)) {
      throw ManifestException('duplicate entry in SHA256SUMS: $name');
    }
    hashes[name] = match.group(1)!;
  }
  return hashes;
}

/// Reads optional release notes, normalizes line endings, and caps the
/// UTF-8 encoded size without splitting a code point.
String readNotes(String? notesPath) {
  if (notesPath == null || notesPath.isEmpty) return '';
  final file = File(notesPath);
  if (!file.existsSync()) return '';
  final text = file.readAsStringSync().replaceAll('\r\n', '\n').trimRight();
  if (utf8.encode(text).length <= maxNotesBytes) return text;
  final buffer = StringBuffer();
  var used = 0;
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    final bytes = utf8.encode(char).length;
    if (used + bytes > maxNotesBytes) break;
    buffer.write(char);
    used += bytes;
  }
  return buffer.toString().trimRight();
}

/// Validates `--published-at` as an ISO-8601 UTC timestamp.
String validatePublishedAt(String value) {
  final trimmed = value.trim();
  if (!_publishedAtPattern.hasMatch(trimmed)) {
    throw ManifestException(
      'published-at must be UTC ISO-8601 ending in Z (got "$trimmed")',
    );
  }
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null || !parsed.isUtc) {
    throw ManifestException('published-at is not a valid UTC timestamp');
  }
  return trimmed;
}

/// Validates the release download base URL and returns it without a trailing
/// slash. Only the canonical GitHub release download path is accepted.
String validateBaseUrl(String baseUrl, String tag) {
  final uri = Uri.tryParse(baseUrl.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'github.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const ManifestException(
      'base-url must be https://github.com/<owner>/<repo>/releases/download/<tag>',
    );
  }
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final repoSegment = RegExp(r'^[A-Za-z0-9_.-]+$');
  if (segments.length != 5 ||
      segments[2] != 'releases' ||
      segments[3] != 'download' ||
      segments[4] != tag ||
      !repoSegment.hasMatch(segments[0]) ||
      !repoSegment.hasMatch(segments[1])) {
    throw ManifestException('base-url must end with /releases/download/$tag');
  }
  final normalized = 'https://github.com/${segments[0]}/${segments[1]}'
      '/releases/download/${segments[4]}';
  if (uri.path !=
      '/${segments[0]}/${segments[1]}'
          '/releases/download/${segments[4]}') {
    throw const ManifestException('base-url contains non-canonical segments');
  }
  return normalized;
}

/// Builds the schema-v1 manifest map in a deterministic key order.
Map<String, Object> buildManifest({
  required String sumsPath,
  required String pubspecPath,
  required String tag,
  required String notesPath,
  required String publishedAt,
  required String baseUrl,
}) {
  final tagVersion = parseStableTag(tag);
  final pubspec = parsePubspecVersion(pubspecPath);
  if (pubspec.version != tagVersion) {
    throw ManifestException(
      'tag $tag does not match pubspec version ${pubspec.version}',
    );
  }
  final normalizedBaseUrl = validateBaseUrl(baseUrl, tag);
  final normalizedPublishedAt = validatePublishedAt(publishedAt);
  final hashes = parseSums(sumsPath);
  final sumsDir = File(sumsPath).parent.path;

  final assets = <String, Object>{};
  for (final entry in requiredAssets.entries) {
    final key = entry.key;
    final filename = entry.value;
    final hash = hashes[filename];
    if (hash == null) {
      throw ManifestException('missing asset in SHA256SUMS: $filename');
    }
    final assetFile = File('$sumsDir/$filename');
    if (!assetFile.existsSync()) {
      throw ManifestException('missing release artifact file: $filename');
    }
    final size = assetFile.lengthSync();
    if (size <= 0) {
      throw ManifestException('release artifact is empty: $filename');
    }
    if (size > maxAssetBytes) {
      throw ManifestException('release artifact exceeds 400 MiB: $filename');
    }
    assets[key] = <String, Object>{
      'url': '$normalizedBaseUrl/$filename',
      'size': size,
      'sha256': hash,
    };
  }

  return <String, Object>{
    'schema': 1,
    'channel': 'stable',
    'version': pubspec.version,
    'build': pubspec.build,
    'tag': tag,
    'published_at': normalizedPublishedAt,
    'notes': readNotes(notesPath),
    'assets': assets,
  };
}

/// Encodes the manifest as deterministic, pretty-printed JSON with a trailing
/// newline.
String encodeManifest(Map<String, Object> manifest) =>
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n';

/// Parses `--key value` pairs and boolean flags from CLI arguments.
Map<String, String> parseArgs(List<String> args) {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--')) {
      throw ManifestException('unexpected argument: $arg');
    }
    if (arg == '--self-test') {
      options['self-test'] = 'true';
      continue;
    }
    if (i + 1 >= args.length) {
      throw ManifestException('missing value for $arg');
    }
    options[arg.substring(2)] = args[++i];
  }
  return options;
}

void _requireOption(Map<String, String> options, String key) {
  final value = options[key];
  if (value == null || value.isEmpty) {
    throw ManifestException('missing required option --$key');
  }
}

int _runCli(Map<String, String> options) {
  _requireOption(options, 'sums');
  _requireOption(options, 'pubspec');
  _requireOption(options, 'tag');
  _requireOption(options, 'base-url');

  final manifest = buildManifest(
    sumsPath: options['sums']!,
    pubspecPath: options['pubspec']!,
    tag: options['tag']!,
    notesPath: options['notes-file'] ?? '',
    publishedAt: options['published-at'] ??
        DateTime.now().toUtc().toIso8601String().replaceFirst(
              RegExp(r'\.\d+Z$'),
              'Z',
            ),
    baseUrl: options['base-url']!,
  );

  final outPath = options['out'] ?? 'update.json';
  if (outPath.split(Platform.pathSeparator).last != 'update.json' &&
      outPath.split('/').last != 'update.json') {
    throw const ManifestException(
      'output filename must be exactly "update.json"',
    );
  }
  File(outPath).writeAsStringSync(encodeManifest(manifest));
  stdout.writeln(
    'Wrote $outPath (${manifest['tag']}, build ${manifest['build']})',
  );
  return 0;
}

void _assertSelfTest(bool condition, String label) {
  if (!condition) {
    throw ManifestException('self-test failed: $label');
  }
}

int _runSelfTest() {
  final temp = Directory.systemTemp.createTempSync(
    'brick_update_manifest_selftest_',
  );
  var cases = 0;
  try {
    void writeArtifacts({List<String> skip = const <String>[]}) {
      const sizes = <String, int>{
        'app-arm64-v8a-release.apk': 101,
        'app-armeabi-v7a-release.apk': 202,
        'app-x86_64-release.apk': 303,
        'app-release.apk': 404,
      };
      final sums = StringBuffer();
      var index = 0;
      for (final entry in sizes.entries) {
        if (skip.contains(entry.key)) continue;
        final file = File('${temp.path}/${entry.key}')
          ..writeAsBytesSync(List<int>.filled(entry.value, index + 1));
        final hash = (String.fromCharCode(97 + index) * 64);
        sums.writeln('$hash  ${file.uri.pathSegments.last}');
        index++;
      }
      File('${temp.path}/SHA256SUMS.txt').writeAsStringSync(sums.toString());
    }

    File('${temp.path}/pubspec.yaml')
        .writeAsStringSync('name: mobile\nversion: 0.4.3+6\n');
    File('${temp.path}/notes.md')
        .writeAsStringSync('- Change one\r\n- Two\r\n');
    writeArtifacts();

    Map<String, Object> build({
      String tag = 'v0.4.3',
      String notes = 'notes.md',
      String publishedAt = '2026-12-30T12:00:00Z',
      String baseUrl =
          'https://github.com/Ajorvpn/brick/releases/download/v0.4.3',
    }) {
      return buildManifest(
        sumsPath: '${temp.path}/SHA256SUMS.txt',
        pubspecPath: '${temp.path}/pubspec.yaml',
        tag: tag,
        notesPath: '${temp.path}/$notes',
        publishedAt: publishedAt,
        baseUrl: baseUrl,
      );
    }

    void expectThrows(void Function() fn, String label) {
      var threw = false;
      try {
        fn();
      } on ManifestException {
        threw = true;
      }
      _assertSelfTest(threw, label);
      cases++;
    }

    // 1. Happy path: shape, order, values, encoding.
    final manifest = build();
    _assertSelfTest(manifest['schema'] == 1, 'schema');
    _assertSelfTest(manifest['channel'] == 'stable', 'channel');
    _assertSelfTest(manifest['version'] == '0.4.3', 'version');
    _assertSelfTest(manifest['build'] == 6, 'build');
    _assertSelfTest(manifest['tag'] == 'v0.4.3', 'tag');
    _assertSelfTest(
      manifest['published_at'] == '2026-12-30T12:00:00Z',
      'published_at',
    );
    _assertSelfTest(manifest['notes'] == '- Change one\n- Two', 'notes');
    final assets = manifest['assets']! as Map<String, Object>;
    _assertSelfTest(
      assets.keys.toList().join(',') ==
          'arm64-v8a,armeabi-v7a,x86_64,universal',
      'asset order',
    );
    final arm64 = assets['arm64-v8a']! as Map<String, Object>;
    _assertSelfTest(arm64['size'] == 101, 'arm64 size');
    _assertSelfTest(arm64['sha256'] == 'a' * 64, 'arm64 hash');
    _assertSelfTest(
      arm64['url'] ==
          'https://github.com/Ajorvpn/brick/releases/download/'
              'v0.4.3/app-arm64-v8a-release.apk',
      'arm64 url',
    );
    final encoded = encodeManifest(manifest);
    _assertSelfTest(encoded.endsWith('\n'), 'trailing newline');
    final decoded = jsonDecode(encoded) as Map<String, dynamic>;
    _assertSelfTest(
      decoded.keys.toList().join(',') ==
          'schema,channel,version,build,tag,published_at,notes,assets',
      'top-level key order',
    );
    cases++;

    // 2. Missing asset.
    writeArtifacts(skip: const <String>['app-release.apk']);
    expectThrows(build, 'missing universal asset');
    writeArtifacts();

    // 3. Bad hash.
    final sumsFile = File('${temp.path}/SHA256SUMS.txt');
    final goodSums = sumsFile.readAsStringSync();
    sumsFile.writeAsStringSync(
      goodSums.replaceFirst(RegExp(r'^[0-9a-f]{64}'), 'Z' * 64),
    );
    expectThrows(build, 'non-hex hash');
    sumsFile.writeAsStringSync(goodSums);

    // 4. Tag/pubspec mismatch.
    expectThrows(() => build(tag: 'v0.4.4'), 'tag/pubspec mismatch');
    expectThrows(
      () => build(
        tag: 'v0.4.3',
        baseUrl: 'https://github.com/Ajorvpn/brick/releases/download/v0.4.4',
      ),
      'base-url tag mismatch',
    );
    expectThrows(
      () => build(
        baseUrl: 'http://github.com/Ajorvpn/brick/releases/download/v0.4.3',
      ),
      'non-https base-url',
    );
    expectThrows(
      () => build(
        baseUrl:
            'https://github.com/Ajorvpn/brick/releases/download/v0.4.3?x=1',
      ),
      'base-url query',
    );
    expectThrows(
      () => build(
        baseUrl: 'https://github.com/Ajor%2Fvpn/brick/releases/download/v0.4.3',
      ),
      'base-url encoded slash',
    );

    // 5. Notes truncation (ASCII and multi-byte UTF-8).
    final longNotes = File('${temp.path}/long-notes.md')
      ..writeAsStringSync('x' * (maxNotesBytes + 500));
    final truncated = build(notes: longNotes.uri.pathSegments.last);
    _assertSelfTest(
      (truncated['notes']! as String).length == maxNotesBytes,
      'notes truncation',
    );
    final unicodeNotes = File('${temp.path}/unicode-notes.md')
      ..writeAsStringSync('ب' * 5000);
    final unicodeResult = build(notes: unicodeNotes.uri.pathSegments.last);
    final unicodeText = unicodeResult['notes']! as String;
    _assertSelfTest(
      utf8.encode(unicodeText).length <= maxNotesBytes,
      'unicode notes byte cap',
    );
    _assertSelfTest(
      utf8.encode(unicodeText).length > maxNotesBytes - 4,
      'unicode notes near cap',
    );
    cases += 2;

    // 6. Published-at validation.
    expectThrows(
      () => build(publishedAt: '2026-12-30 12:00:00'),
      'non-ISO published-at',
    );
    expectThrows(
      () => build(publishedAt: '2026-12-30T12:00:00+03:30'),
      'non-UTC published-at',
    );

    // 7. Pubspec without +build.
    File('${temp.path}/pubspec-nobuild.yaml')
        .writeAsStringSync('name: mobile\nversion: 0.4.3\n');
    expectThrows(() {
      buildManifest(
        sumsPath: '${temp.path}/SHA256SUMS.txt',
        pubspecPath: '${temp.path}/pubspec-nobuild.yaml',
        tag: 'v0.4.3',
        notesPath: '',
        publishedAt: '2026-12-30T12:00:00Z',
        baseUrl: 'https://github.com/Ajorvpn/brick/releases/download/v0.4.3',
      );
    }, 'pubspec without build number');

    stdout.writeln('SELF-TEST PASS ($cases cases)');
    return 0;
  } finally {
    temp.deleteSync(recursive: true);
  }
}

void main(List<String> args) {
  try {
    final options = parseArgs(args);
    final code =
        options.containsKey('self-test') ? _runSelfTest() : _runCli(options);
    exitCode = code;
  } on ManifestException catch (error) {
    stderr.writeln('ERROR: ${error.message}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln('ERROR: ${error.message}');
    exitCode = 1;
  }
}
