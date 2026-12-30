// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

const String testRepo = 'Ajorvpn/brick';
const String testVersion = '0.4.3';
const String testTag = 'v0.4.3';
const int testBuild = 6;

String testSha256(int seed) => seed.toRadixString(16).padLeft(64, '0');

String testAssetUrl({
  required String assetKey,
  String version = testVersion,
  String repo = testRepo,
}) {
  final fileName = assetKey == 'universal'
      ? 'app-release.apk'
      : 'app-$assetKey-release.apk';
  return 'https://github.com/$repo/releases/download/v$version/$fileName';
}

Map<String, Object?> testAssetJson({
  required String assetKey,
  int? size,
  String? sha256,
  String? url,
  String version = testVersion,
  String repo = testRepo,
}) {
  final defaultSizes = <String, int>{
    'arm64-v8a': 82000000,
    'armeabi-v7a': 76000000,
    'x86_64': 87000000,
    'universal': 239000000,
  };
  return <String, Object?>{
    'url':
        url ?? testAssetUrl(assetKey: assetKey, version: version, repo: repo),
    'size': size ?? defaultSizes[assetKey] ?? 1000,
    'sha256': sha256 ?? testSha256(assetKey.hashCode & 0xff),
  };
}

Map<String, Object?> testManifestJson({
  Object? schema = 1,
  Object? channel = 'stable',
  Object? version = testVersion,
  Object? build = testBuild,
  Object? tag = testTag,
  Object? publishedAt = '2026-12-30T12:00:00Z',
  Object? notes = '- Change one\n- Change two',
  Map<String, Object?>? assets,
  String repo = testRepo,
  Map<String, Object?> extraTopLevel = const <String, Object?>{},
}) {
  return <String, Object?>{
    'schema': schema,
    'channel': channel,
    'version': version,
    'build': build,
    'tag': tag,
    'published_at': publishedAt,
    'notes': notes,
    'assets':
        assets ??
        <String, Object?>{
          for (final key in const <String>[
            'arm64-v8a',
            'armeabi-v7a',
            'x86_64',
            'universal',
          ])
            key: testAssetJson(assetKey: key, repo: repo),
        },
    ...extraTopLevel,
  };
}

String testManifestString({
  Object? schema = 1,
  Object? channel = 'stable',
  Object? version = testVersion,
  Object? build = testBuild,
  Object? tag = testTag,
  Object? publishedAt = '2026-12-30T12:00:00Z',
  Object? notes = '- Change one\n- Change two',
  Map<String, Object?>? assets,
  String repo = testRepo,
  Map<String, Object?> extraTopLevel = const <String, Object?>{},
}) {
  return jsonEncode(
    testManifestJson(
      schema: schema,
      channel: channel,
      version: version,
      build: build,
      tag: tag,
      publishedAt: publishedAt,
      notes: notes,
      assets: assets,
      repo: repo,
      extraTopLevel: extraTopLevel,
    ),
  );
}
