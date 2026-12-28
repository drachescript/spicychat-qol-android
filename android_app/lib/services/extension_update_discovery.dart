import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'extension_host_policy.dart';
import 'extension_inventory.dart';
import 'extension_inventory_store.dart';
import 'extension_package_staging.dart';
import 'extension_repository_reader.dart';
import 'official_extension_catalogue.dart';

typedef ExtensionPublicReader = Future<List<int>> Function(Uri uri, {required int maxBytes});
typedef ExtensionRepositoryVerifier = Future<ExtensionRepositoryIdentity> Function(ExtensionSource source);

class ExtensionDiscoveredUpdate {
  final ExtensionPackageManifest manifest;
  final String? releaseTag;
  final bool requiresPermissionReview;

  const ExtensionDiscoveredUpdate(this.manifest, this.releaseTag,
      {required this.requiresPermissionReview});
}

/// Discover immutable candidate metadata, without downloading script files,
/// activating a package, or silently changing an extension's channel.
class ExtensionUpdateDiscovery {
  final ExtensionPublicReader _read;
  final ExtensionRepositoryVerifier _verify;
  ExtensionUpdateDiscovery({ExtensionPublicReader? reader, ExtensionRepositoryVerifier? verifier})
      : _read = reader ?? ExtensionRepositoryReader.readPublicGithub,
        _verify = verifier ?? ExtensionRepositoryReader.verify;

  static bool _matches(RegExp pattern, String value) =>
      pattern.matchAsPrefix(value)?.end == value.length;

  Future<ExtensionDiscoveredUpdate?> discover({
    required ExtensionInventoryEntry entry,
    required ExtensionCatalogueSnapshot catalogue,
    required int hostApi,
    required int androidSdk,
    required Set<String> supportedPermissions,
    required bool Function() isCurrent,
  }) async {
    final installed = entry.installed;
    if (installed == null || !entry.sourceApproved) {
      throw StateError('Only installed and approved extensions can check for updates');
    }
    final source = entry.repository;
    final clock = Stopwatch()..start();
    Duration remaining() {
      final left = const Duration(minutes: 2) - clock.elapsed;
      if (left <= Duration.zero || !isCurrent()) {
        throw StateError('Extension check expired or backgrounded');
      }
      return left;
    }
    final age = DateTime.now().toUtc().difference(catalogue.checkedAt);
    if (!catalogue.fresh || age.isNegative || age > const Duration(minutes: 5)) {
      throw StateError('Fresh official catalogue required');
    }
    Future<void> verifySource() async {
      if (!source.matches(await _verify(source.source).timeout(remaining()))) {
        throw const FormatException('GitHub repository identity changed');
      }
      remaining();
    }
    await verifySource();
    final exact = catalogue.registry.findExact(source);
    if (exact != null) {
      if (!exact.matchesManagedCompatibility(verifiedRepository: source,
          channel: entry.channel, hostApi: hostApi, androidSdk: androidSdk, updating: true)) {
        throw StateError('Listed extension does not support this update channel/host');
      }
    } else if (catalogue.registry.entries.any((e) =>
        e.repository.githubRepositoryId == source.githubRepositoryId ||
        e.repository.source.identity == source.source.identity)) {
      throw StateError('Repository conflicts with the official catalogue');
    }

    Future<dynamic> api(String path, {Map<String,String>? query}) async {
      final raw = await _read(Uri.https('api.github.com',
          '/repos/${source.source.identity}/$path', query),
          maxBytes: 256 * 1024).timeout(remaining());
      remaining();
      if (raw.length > 256 * 1024) throw const FormatException('Oversized GitHub metadata');
      return jsonDecode(utf8.decode(raw));
    }

    String? tag;
    Map<String,dynamic> release(dynamic raw, {required bool prerelease}) {
      if (raw is! Map<String,dynamic> || raw['draft'] != false ||
          raw['prerelease'] != prerelease || raw['tag_name'] is! String ||
          !_matches(RegExp(r'[A-Za-z0-9][A-Za-z0-9._+-]{0,79}'),raw['tag_name'] as String)) {
        throw const FormatException('Invalid release identity or channel');
      }
      return raw;
    }

    if (entry.channel == ExtensionUpdateChannel.stable) {
      tag = release(await api('releases/latest'), prerelease:false)['tag_name'] as String;
    } else if (entry.channel == ExtensionUpdateChannel.prerelease) {
      final raw = await api('releases', query:{'per_page':'10'});
      if (raw is! List || raw.length > 10) throw const FormatException('Invalid release list');
      final candidates = <Map<String,dynamic>>[];
      for (final row in raw) {
        if (row is Map && row['draft'] == false && row['prerelease'] == true) {
          final value = release(row, prerelease:true);
          if (value['published_at'] is! String ||
              DateTime.tryParse(value['published_at'] as String) == null) {
            throw const FormatException('Invalid prerelease publication date');
          }
          candidates.add(value);
        }
      }
      if (candidates.isEmpty) throw StateError('No prerelease in bounded release listing');
      candidates.sort((a,b) => DateTime.parse(b['published_at'] as String)
          .compareTo(DateTime.parse(a['published_at'] as String)));
      tag = candidates.first['tag_name'] as String;
    }
    final ref = tag == null ? 'heads/main' : 'tags/$tag';

    Future<String> resolveCommit() async {
      final response = await api('git/ref/$ref');
      if (response is! Map || response['ref'] != 'refs/$ref') {
        throw const FormatException('GitHub ref identity mismatch');
      }
      dynamic object = response['object'];
      for (var i = 0; i < 5; i++) {
        if (object is! Map || object['sha'] is! String ||
            !_matches(RegExp(r'[0-9a-f]{40}'), object['sha'] as String)) {
          throw const FormatException('Invalid ref object');
        }
        final sha = object['sha'] as String;
        if (object['type'] == 'commit') return sha;
        if (tag == null || object['type'] != 'tag') {
          throw const FormatException('Ref does not resolve to a commit');
        }
        final annotated = await api('git/tags/$sha');
        if (annotated is! Map || annotated['sha'] != sha) {
          throw const FormatException('Annotated tag identity mismatch');
        }
        object = annotated['object'];
      }
      throw const FormatException('Excessively nested tag');
    }

    final commit = await resolveCommit();
    final bytes = await _read(Uri.https('raw.githubusercontent.com',
        '/${source.source.identity}/$commit/${ExtensionPackageManifest.manifestPath}'),
        maxBytes: 256 * 1024).timeout(remaining());
    remaining();
    final manifest = ExtensionPackageManifest.parse(bytes, repository:source,
        commit:commit, expectedManifestSha256:sha256.convert(bytes).toString(),
        supportedHostApi:hostApi, supportedPermissions:supportedPermissions);
    if (tag != null && tag != manifest.identity.version && tag != 'v${manifest.identity.version}') {
      throw const FormatException('Release tag and package version disagree');
    }
    if (await resolveCommit() != commit) throw StateError('GitHub ref changed during discovery');
    await verifySource();
    if (commit == installed.commit && !installed.matches(manifest.identity)) {
      throw const FormatException('Immutable installed package identity changed');
    }
    if (installed.matches(manifest.identity)) return null;
    return ExtensionDiscoveredUpdate(manifest, tag,
        requiresPermissionReview: entry.needsApproval(source, manifest.identity));
  }
}

typedef ExtensionCandidateCheck = Future<ExtensionDiscoveredUpdate?> Function(
    ExtensionInventoryEntry entry, bool Function() isCurrent);

class ExtensionCheckOutcome {
  final ExtensionRepositoryIdentity repository;
  final ExtensionDiscoveredUpdate? candidate;
  final bool successful;
  const ExtensionCheckOutcome(this.repository, this.candidate, {required this.successful});
}

/// Foreground-driven, one installed package per invocation. No timer or
/// background service is created here. Failure cooldown is process-local;
/// successful check times are persisted only after exact inventory CAS.
class ExtensionUpdateCoordinator {
  final ExtensionInventoryStore inventory;
  final ExtensionCandidateCheck check;
  final DateTime Function() now;
  final _retryAfter = <String, DateTime>{};
  bool _busy = false;

  ExtensionUpdateCoordinator(this.inventory, this.check, {DateTime Function()? clock})
      : now = clock ?? DateTime.now;

  Future<ExtensionCheckOutcome?> checkNext({
    required bool Function() foreground,
    required bool Function() safeMode,
    ExtensionRepositoryIdentity? manual,
  }) async {
    bool current() => foreground() && !safeMode();
    if (_busy || !current()) return null;
    _busy = true;
    try {
      final snapshot = await inventory.load();
      if (!current()) return null;
      final time = now();
      final candidates = snapshot.inventory.entries.where((e) =>
          e.installed != null && e.sourceApproved &&
          (manual != null ? e.repository.matches(manual) :
              e.updateDue(time) && !(_retryAfter[e.repository.key]?.isAfter(time) ?? false))).toList();
      // Bound retry state to current installed identities.
      final installedKeys = snapshot.inventory.entries.where((e) => e.installed != null)
          .map((e) => e.repository.key).toSet();
      _retryAfter.removeWhere((key, _) => !installedKeys.contains(key));
      candidates.sort((a,b) {
        final order = (a.lastSuccessfulCheck ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(b.lastSuccessfulCheck ?? DateTime.fromMillisecondsSinceEpoch(0));
        return order != 0 ? order : a.repository.key.compareTo(b.repository.key);
      });
      if (candidates.isEmpty) return null;
      final entry = candidates.first;
      try {
        final candidate = await check(entry,current);
        if (!current()) return null;
        if (candidate != null &&
            !entry.repository.matches(candidate.manifest.repository)) {
          throw const FormatException('Update result belongs to another repository');
        }
        final updated = ExtensionInventoryEntry(repository:entry.repository,
            channel:entry.channel,enabled:entry.enabled,automaticUpdates:entry.automaticUpdates,
            sourceApproved:entry.sourceApproved,approvedPermissions:entry.approvedPermissions,
            installed:entry.installed,previous:entry.previous,lastSuccessfulCheck:now().toUtc());
        await inventory.save(ExtensionInventory([
          ...snapshot.inventory.entries.where((e) => !e.repository.matches(entry.repository)),
          updated,
        ]), expected:snapshot);
        _retryAfter.remove(entry.repository.key);
        if (!current()) return null;
        return ExtensionCheckOutcome(entry.repository,candidate,successful:true);
      } catch (_) {
        if (!current()) return null;
        _retryAfter[entry.repository.key] = now().add(const Duration(minutes:30));
        return ExtensionCheckOutcome(entry.repository,null,successful:false);
      }
    } finally { _busy = false; }
  }
}
