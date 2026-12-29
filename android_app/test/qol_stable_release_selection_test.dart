import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/qol_update_service.dart';

void main() {
  test('stable fallback never falls below bundled or active version', () {
    expect(QolUpdateService.meetsVersionFloor('0.3.33', '0.3.34', null), isFalse);
    expect(QolUpdateService.meetsVersionFloor('0.3.34', '0.3.34', null), isTrue);
    expect(QolUpdateService.meetsVersionFloor('0.3.35', '0.3.34', '0.3.36'), isFalse);
    expect(QolUpdateService.meetsVersionFloor('0.3.36', '0.3.34', '0.3.35'), isTrue);
    expect(QolUpdateService.meetsVersionFloor('unknown', '0.3.34', null), isFalse);
  });

  Map<String, dynamic> release(String tag, {bool draft = false,
      bool prerelease = false}) => {
    'tag_name': tag, 'draft': draft, 'prerelease': prerelease,
  };

  test('stable release ordering is numeric, unique and excludes previews', () {
    expect(QolUpdateService.stableReleaseTags([
      release('v0.3.9'), release('v0.3.36'), release('v0.3.35'),
      release('v0.3.36'), release('v0.4.0', draft: true),
      release('v0.5.0', prerelease: true), release('dev-build'),
      null, {'tag_name': 'v9.0.0'},
    ]), ['v0.3.36', 'v0.3.35', 'v0.3.9']);
  });

  test('empty stable release window returns no candidates', () {
    expect(QolUpdateService.stableReleaseTags([]), isEmpty);
    expect(QolUpdateService.stableReleaseTags([
      release('v0.4.0', prerelease: true),
    ]), isEmpty);
  });

  test('pagination finds stable candidates beyond the first 100 releases', () async {
    final pages = <int>[];
    final tags = await QolUpdateService.collectStableReleaseTags((page) async {
      pages.add(page);
      if (page == 1) {
        return List.generate(100, (i) => release('v0.4.${i + 1}'));
      }
      return [release('v0.3.36'), release('v0.5.0'),
        release('v0.4.100')];
    });
    expect(pages, [1, 2]);
    expect(tags.first, 'v0.5.0');
    expect(tags.last, 'v0.3.36');
    expect(tags.length, 102);
  });

  test('pagination requests terminal empty page for exact page size', () async {
    final pages = <int>[];
    final tags = await QolUpdateService.collectStableReleaseTags((page) async {
      pages.add(page);
      return page == 1
          ? List.generate(100, (i) => release('v0.4.$i'))
          : [];
    });
    expect(pages, [1, 2]);
    expect(tags.length, 100);
  });

  test('invalid later page fails instead of silently truncating history', () async {
    await expectLater(
      QolUpdateService.collectStableReleaseTags((page) async =>
          page == 1 ? List.generate(100, (i) => release('v0.4.$i')) : {}),
      throwsFormatException,
    );
  });

  const sha36 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const sha35 = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  Map<String, dynamic> manifest(String version, {int bridge = 1,
      bool loader = false}) => {
    'version': version,
    'androidCompatibility': {'minBridgeVersion': bridge},
    'content_scripts': [
      {'js': ['content/core.js',
        if (loader) 'content/on-demand-modules.js']},
    ],
  };

  test('stable selection avoids unreviewed native versions and catches up',
      () async {
    final resolved = <String>[];
    final skipped = <String>[];
    final selected = await QolUpdateService.selectStableRelease(
      ['v0.4.1', 'v0.3.39', 'v0.3.38', 'v0.3.37', 'v0.3.36'],
      bundledVersion: '0.3.34',
      activeVersion: '0.3.34',
      resolveCommit: (tag) async {
        resolved.add(tag);
        return {'sha': sha36};
      },
      fetchManifest: (_) async => manifest('0.3.38'),
      fetchLoader: (_) async => throw StateError('unexpected loader fetch'),
      onSkipped: skipped.add,
    );
    expect(selected, (sha: sha36, version: '0.3.38'));
    expect(resolved, ['v0.3.38']);
    expect(skipped, ['0.4.1', '0.3.39']);
  });

  test('explicit bridge and loader incompatibility permits fallback', () async {
    for (final rejectLoader in [false, true]) {
      final skipped = <String>[];
      final selected = await QolUpdateService.selectStableRelease(
        ['v0.3.36', 'v0.3.35'],
        bundledVersion: '0.3.34',
        activeVersion: '0.3.34',
        resolveCommit: (tag) async =>
            {'sha': tag == 'v0.3.36' ? sha36 : sha35},
        fetchManifest: (sha) async => sha == sha36
            ? manifest('0.3.36', bridge: rejectLoader ? 1 : 999,
                loader: rejectLoader)
            : manifest('0.3.35'),
        fetchLoader: (_) async => 'incompatible loader',
        onSkipped: skipped.add,
      );
      expect(selected, (sha: sha35, version: '0.3.35'));
      expect(skipped, ['0.3.36']);
    }
  });

  test('transport failure during loader fetch never selects an older release',
      () async {
    final resolved = <String>[];
    await expectLater(
      QolUpdateService.selectStableRelease(
        ['v0.3.36', 'v0.3.35'],
        bundledVersion: '0.3.34',
        activeVersion: null,
        resolveCommit: (tag) async {
          resolved.add(tag);
          return {'sha': sha36};
        },
        fetchManifest: (_) async => manifest('0.3.36', loader: true),
        fetchLoader: (_) async => throw StateError('transport disconnected'),
      ),
      throwsA(isA<StateError>().having((e) => e.message, 'message',
          'transport disconnected')),
    );
    expect(resolved, ['v0.3.36']);
  });

  test('manifest identity mismatch aborts rather than falling back', () async {
    final resolved = <String>[];
    await expectLater(
      QolUpdateService.selectStableRelease(
        ['v0.3.36', 'v0.3.35'],
        bundledVersion: '0.3.34',
        activeVersion: null,
        resolveCommit: (tag) async {
          resolved.add(tag);
          return {'sha': sha36};
        },
        fetchManifest: (_) async => manifest('0.3.35'),
        fetchLoader: (_) async => '',
      ),
      throwsFormatException,
    );
    expect(resolved, ['v0.3.36']);
  });

  test('incompatible active version cannot trigger a downgrade', () async {
    final resolved = <String>[];
    await expectLater(
      QolUpdateService.selectStableRelease(
        ['v0.3.36', 'v0.3.35', 'v0.3.34'],
        bundledVersion: '0.3.34',
        activeVersion: '0.3.36',
        resolveCommit: (tag) async {
          resolved.add(tag);
          return {'sha': sha36};
        },
        fetchManifest: (_) async => manifest('0.3.36', bridge: 999),
        fetchLoader: (_) async => '',
      ),
      throwsStateError,
    );
    expect(resolved, ['v0.3.36']);
  });
}
