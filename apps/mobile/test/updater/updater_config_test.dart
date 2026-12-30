// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/updater/domain/updater_config.dart';

void main() {
  group('compile-time repository configuration', () {
    test('defaults to the production repository and is valid', () {
      expect(kDefaultUpdaterRepo, 'Ajorvpn/brick');
      expect(kUpdaterRepo, kDefaultUpdaterRepo);
      expect(isValidUpdaterRepo(kUpdaterRepo), isTrue);
    });

    test('pins the production signer fingerprint', () {
      expect(
        kUpdaterSignerSha256,
        '563daf7196c565ad432bf5800e2a9eaae0a10918b0489e7965e63d973827303b',
      );
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(kUpdaterSignerSha256), isTrue);
    });

    test('validates owner/name repository identifiers', () {
      for (final repo in <String>[
        'Ajorvpn/brick',
        'Ajorvpn/brick-updater-test',
        'a/b',
        'owner/repo.name',
        'owner/repo_name',
      ]) {
        expect(isValidUpdaterRepo(repo), isTrue, reason: repo);
      }
      for (final repo in <String>[
        '',
        'owner',
        'owner/repo/extra',
        '/repo',
        'owner/',
        '../repo',
        'owner/..',
        'owner/.',
        'owner/repo..name',
        'owner/repo?x=1',
        'owner/repo#frag',
        'owner/repo%2f',
        'owner/repo name',
        r'owner/repo\name',
        '-owner/repo',
        'owner/-repo',
        'owner/.hidden',
      ]) {
        expect(isValidUpdaterRepo(repo), isFalse, reason: repo);
      }
    });

    test('derives the three manifest URLs in failover order', () {
      final urls = resolveUpdaterManifestUrls();
      expect(
        urls.map((uri) => uri.toString()).toList(),
        equals(<String>[
          'https://raw.githubusercontent.com/Ajorvpn/brick/updates/update.json',
          'https://cdn.jsdelivr.net/gh/Ajorvpn/brick@updates/update.json',
          'https://github.com/Ajorvpn/brick/releases/latest/download/update.json',
        ]),
      );
      expect(urls.every(isAllowedUpdaterHopUrl), isTrue);
    });

    test('derives URLs for an E2E repository override', () {
      final urls = resolveUpdaterManifestUrls(
        repo: 'Ajorvpn/brick-updater-test',
      );
      expect(
        urls.map((uri) => uri.toString()).toList(),
        equals(<String>[
          'https://raw.githubusercontent.com/Ajorvpn/brick-updater-test/updates/update.json',
          'https://cdn.jsdelivr.net/gh/Ajorvpn/brick-updater-test@updates/update.json',
          'https://github.com/Ajorvpn/brick-updater-test/releases/latest/download/update.json',
        ]),
      );
    });

    test('fails closed for an invalid repository override', () {
      expect(resolveUpdaterManifestUrls(repo: '../evil'), isEmpty);
      expect(resolveUpdaterManifestUrls(repo: ''), isEmpty);
    });
  });

  group('hop URL policy', () {
    test('accepts HTTPS URLs on allowlisted hosts', () {
      for (final url in <String>[
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://raw.githubusercontent.com/Ajorvpn/brick/updates/update.json',
        'https://cdn.jsdelivr.net/gh/Ajorvpn/brick@updates/update.json',
        'https://objects.githubusercontent.com/github-production-release-asset/123?sig=abc',
        'https://release-assets.githubusercontent.com/signed/path?token=abc',
        'https://github.com:443/path',
      ]) {
        expect(isAllowedUpdaterHopUrl(Uri.parse(url)), isTrue, reason: url);
      }
    });

    test(
      'rejects downgrades, other hosts, credentials, ports, and fragments',
      () {
        for (final url in <String>[
          'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
          'https://evil.example/path',
          'https://github.com.evil.example/path',
          'https://sub.github.com/path',
          'https://user:pass@github.com/path',
          'https://github.com:8443/path',
          'https://github.com/path#fragment',
          'https://github.com',
          'ftp://github.com/path',
        ]) {
          expect(isAllowedUpdaterHopUrl(Uri.parse(url)), isFalse, reason: url);
        }
      },
    );
  });

  group('asset URL policy', () {
    test('accepts only plain GitHub release asset URLs for the repo', () {
      expect(
        isAllowedAssetUrl(
          Uri.parse(
            'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app-arm64-v8a-release.apk',
          ),
        ),
        isTrue,
      );
      expect(
        isAllowedAssetUrl(
          Uri.parse(
            'https://github.com/Ajorvpn/brick/releases/download/release/v0.4.3/app-release.apk',
          ),
        ),
        isTrue,
      );
      expect(
        isAllowedAssetUrl(
          Uri.parse(
            'https://github.com/Ajorvpn/brick-updater-test/releases/download/v0.4.3/app-release.apk',
          ),
          repo: 'Ajorvpn/brick-updater-test',
        ),
        isTrue,
      );
      expect(
        isAllowedAssetUrl(
          Uri.parse(
            'https://github.com/Ajorvpn/brick-updater-test/releases/download/v0.4.3/app-release.apk',
          ),
        ),
        isFalse,
      );
    });

    test('rejects query, fragment, userinfo, port, and traversal', () {
      const objectHostUrl =
          'https://objects.githubusercontent.com/Ajorvpn/brick/releases/'
          'download/v0.4.3/app.apk';
      for (final url in <String>[
        'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        objectHostUrl,
        'https://github.com/Ajorvpn/other/releases/download/v0.4.3/app.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk?token=1',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk#frag',
        'https://user@github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://github.com:8443/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
        'https://github.com/Ajorvpn/brick/releases/download/',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/',
        'https://github.com/Ajorvpn/brick/releases/download/../../evil.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/%2e%2e/evil.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/a%2fb.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/a%5cb.apk',
        'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/a b.apk',
      ]) {
        expect(isAllowedAssetUrl(Uri.parse(url)), isFalse, reason: url);
      }
      expect(
        isAllowedAssetUrl(
          Uri.parse(
            'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
          ),
          repo: '../evil',
        ),
        isFalse,
      );
    });
  });

  group('redirect resolution', () {
    final base = Uri.parse(
      'https://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
    );

    test('follows relative and allowlisted absolute HTTPS redirects', () {
      expect(
        resolveAllowedUpdaterRedirect(base, '/new/location')?.toString(),
        'https://github.com/new/location',
      );
      expect(
        resolveAllowedUpdaterRedirect(
          base,
          'https://objects.githubusercontent.com/path?sig=abc',
        )?.toString(),
        'https://objects.githubusercontent.com/path?sig=abc',
      );
    });

    test(
      'rejects downgrade, disallowed hosts, credentials, and malformed values',
      () {
        for (final location in <String?>[
          null,
          '',
          'http://github.com/Ajorvpn/brick/releases/download/v0.4.3/app.apk',
          'http://objects.githubusercontent.com/path',
          'https://evil.example/path',
          'https://user:pass@github.com/path',
          'https://github.com/path#fragment',
          '//evil.example/path',
          'https://github.com/path\u0000',
          'https://github.com/${'a' * 5000}',
          'http://[bad',
        ]) {
          expect(
            resolveAllowedUpdaterRedirect(base, location),
            isNull,
            reason: location,
          );
        }
      },
    );
  });
}
