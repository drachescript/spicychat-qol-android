import 'dart:io';

import 'package:crypto/crypto.dart';

import 'extension_inventory.dart';
import 'extension_repository_reader.dart';
import 'official_extension_registry.dart';

typedef ExtensionFileReader = Future<List<int>> Function(String path, int expectedSize);
typedef ExtensionIdentityVerifier = Future<ExtensionRepositoryIdentity> Function();

class ExtensionFileSpec {
  final String path;
  final int bytes;
  final String digest;
  const ExtensionFileSpec._(this.path, this.bytes, this.digest);
}

/// A native host package is a manifest plus commit-pinned individual files.
/// Existing browser manifests alone are deliberately not accepted.
class ExtensionPackageManifest {
  static const manifestPath = 'android-extension.json';
  static const maxFiles = 512;
  static const maxFileBytes = 8 * 1024 * 1024;
  static const maxTotalBytes = 32 * 1024 * 1024;
  final ExtensionRepositoryIdentity repository;
  final ExtensionPackageIdentity identity;
  final List<ExtensionFileSpec> files;
  final List<String> scripts;
  final List<String> styles;

  ExtensionPackageManifest._(this.repository, this.identity,
      List<ExtensionFileSpec> files, List<String> scripts, List<String> styles)
      : files = List.unmodifiable(files), scripts = List.unmodifiable(scripts),
        styles = List.unmodifiable(styles);

  static bool _match(RegExp pattern, String value) =>
      pattern.matchAsPrefix(value)?.end == value.length;

  static bool validPath(String path) {
    if (path.length > 240 || path.isEmpty || path.toLowerCase() == manifestPath) return false;
    return path.split('/').every((part) =>
        _match(RegExp(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,79}'), part) &&
        !part.endsWith('.') && !const {'con','prn','aux','nul',
          'com1','com2','com3','com4','com5','com6','com7','com8','com9',
          'lpt1','lpt2','lpt3','lpt4','lpt5','lpt6','lpt7','lpt8','lpt9'}
            .contains(part.split('.').first.toLowerCase()));
  }

  static ExtensionPackageManifest parse(List<int> raw, {
    required ExtensionRepositoryIdentity repository,
    required String commit,
    required String expectedManifestSha256,
    required int supportedHostApi,
    required Set<String> supportedPermissions,
  }) {
    if (raw.length > OfficialExtensionRegistry.maxBytes ||
        !_match(RegExp(r'[0-9a-f]{40}'), commit) ||
        !_match(RegExp(r'[0-9a-f]{64}'), expectedManifestSha256) ||
        sha256.convert(raw).toString() != expectedManifestSha256) {
      throw const FormatException('Package manifest identity mismatch');
    }
    final json = decodeStrictExtensionJson(raw);
    const keys = {'schemaVersion','repository','repositoryId','version','hostApi',
      'permissions','files','contentScripts','styles'};
    if (json is! Map<String, dynamic> || json.length != keys.length ||
        !json.keys.every(keys.contains) || json['schemaVersion'] != 1 ||
        json['repository'] != repository.source.identity ||
        json['repositoryId'] is! int ||
        json['repositoryId'] != repository.githubRepositoryId ||
        json['version'] is! String || json['hostApi'] is! int ||
        json['hostApi'] != supportedHostApi) {
      throw const FormatException('Invalid or incompatible native package manifest');
    }
    final permissions = _strings(json['permissions'], 64).toSet();
    if (!supportedPermissions.containsAll(permissions)) {
      throw const FormatException('Unsupported requested package permission');
    }
    final rawFiles = json['files'];
    if (rawFiles is! List || rawFiles.isEmpty || rawFiles.length > maxFiles) {
      throw const FormatException('Invalid package file count');
    }
    var total = 0;
    final names = <String>{};
    final files = <ExtensionFileSpec>[];
    for (final row in rawFiles) {
      if (row is! Map<String,dynamic> || row.length != 3 ||
          row['path'] is! String || row['bytes'] is! int || row['sha256'] is! String) {
        throw const FormatException('Invalid package file record');
      }
      final path = row['path'] as String;
      final size = row['bytes'] as int;
      final digest = row['sha256'] as String;
      if (!validPath(path) || !names.add(path.toLowerCase()) ||
          size < 1 || size > maxFileBytes || !_match(RegExp(r'[0-9a-f]{64}'), digest)) {
        throw const FormatException('Unsafe, duplicate or oversized package file');
      }
      total += size;
      if (total > maxTotalBytes) throw const FormatException('Package exceeds total size limit');
      files.add(ExtensionFileSpec._(path, size, digest));
    }
    for (final name in names) {
      final parts = name.split('/');
      for (var i = 1; i < parts.length; i++) {
        if (names.contains(parts.take(i).join('/'))) {
          throw const FormatException('Conflicting file and directory paths');
        }
      }
    }
    final exact = files.map((file) => file.path).toSet();
    final scripts = _strings(json['contentScripts'], 128);
    final styles = _strings(json['styles'], 64);
    if (scripts.isEmpty || scripts.any((p) => !exact.contains(p) || !p.endsWith('.js')) ||
        styles.any((p) => !exact.contains(p) || !p.endsWith('.css'))) {
      throw const FormatException('Unregistered package entry point');
    }
    return ExtensionPackageManifest._(repository, ExtensionPackageIdentity(
      version: json['version'] as String, commit: commit,
      sha256: expectedManifestSha256, hostApi: supportedHostApi,
      requestedPermissions: permissions,
    ), files, scripts, styles);
  }

  static List<String> _strings(dynamic value, int max) {
    if (value is! List || value.length > max ||
        value.any((v) => v is! String) || value.toSet().length != value.length) {
      throw const FormatException('Invalid package list');
    }
    return value.cast<String>();
  }
}

/// Staged bytes are deliberately not an installed package. Only an eventual
/// native transaction may activate them after separate authorization.
class StagedExtensionPackage {
  final Directory directory;
  final ExtensionPackageManifest manifest;
  const StagedExtensionPackage._(this.directory, this.manifest);
}

class ExtensionPackageStager {
  final Directory root;
  ExtensionPackageStager(this.root);

  /// Only native code supplies an independently pinned manifest identity.
  /// No archive extraction, redirects, executable loading or retry on failure.
  Future<StagedExtensionPackage> stage({
    required List<int> rawManifest,
    required ExtensionRepositoryIdentity repository,
    required String commit,
    required String manifestSha256,
    required int hostApi,
    required Set<String> supportedPermissions,
    required ExtensionFileReader readFile,
    required ExtensionIdentityVerifier verifyIdentity,
    bool Function()? isCurrent,
  }) async {
    final pinnedManifest = List<int>.of(rawManifest);
    final manifest = ExtensionPackageManifest.parse(pinnedManifest,
        repository: repository, commit: commit, expectedManifestSha256: manifestSha256,
        supportedHostApi: hostApi, supportedPermissions: supportedPermissions);
    final clock = Stopwatch()..start();
    Duration left() {
      final time = const Duration(minutes: 3) - clock.elapsed;
      if (time <= Duration.zero || isCurrent?.call() == false) {
        throw StateError('Package staging canceled or expired');
      }
      return time;
    }
    if (!repository.matches(await verifyIdentity().timeout(left()))) {
      throw const FormatException('GitHub repository identity changed');
    }
    await root.create(recursive: true);
    final directory = await root.createTemp('package-');
    var complete = false;
    try {
      for (final spec in manifest.files) {
        final bytes = await readFile(spec.path, spec.bytes).timeout(left());
        left();
        if (bytes.length != spec.bytes || sha256.convert(bytes).toString() != spec.digest) {
          throw const FormatException('Package file checksum mismatch');
        }
        final file = File('${directory.path}/${spec.path}');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes, flush: true);
      }
      if (!repository.matches(await verifyIdentity().timeout(left()))) {
        throw const FormatException('GitHub repository changed during staging');
      }
      left();
      await File('${directory.path}/${ExtensionPackageManifest.manifestPath}')
          .writeAsBytes(pinnedManifest, flush: true);
      // Re-read all files before returning staged evidence.
      for (final spec in manifest.files) {
        left();
        final file = File('${directory.path}/${spec.path}');
        if (await file.length() != spec.bytes ||
            (await sha256.bind(file.openRead()).first).toString() != spec.digest) {
          throw const FormatException('Staged package readback mismatch');
        }
      }
      left();
      complete = true;
      return StagedExtensionPackage._(directory, manifest);
    } finally {
      if (!complete) {
        try { await directory.delete(recursive: true); } on FileSystemException {
          // Uncommitted staging directories are never runtime candidates.
        }
      }
    }
  }

  /// A GitHub file transport bound to the already verified repository and
  /// immutable commit; no branch or user-controlled external download URL.
  static ExtensionFileReader githubReader(ExtensionRepositoryIdentity repository, String commit) {
    if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(commit)) throw const FormatException('Invalid commit');
    return (path, size) {
      if (!ExtensionPackageManifest.validPath(path)) throw const FormatException('Invalid path');
      return ExtensionRepositoryReader.readPublicGithub(
        Uri.https('raw.githubusercontent.com', '/${repository.source.identity}/$commit/$path'),
        maxBytes: size,
      );
    };
  }
}
