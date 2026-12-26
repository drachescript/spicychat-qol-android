import 'extension_host_policy.dart';

/// A repository name can be renamed or reused. Bind approval to the
/// immutable GitHub numeric repository ID AND canonical repository name.
class ExtensionRepositoryIdentity {
  final ExtensionSource source;
  final int githubRepositoryId;

  ExtensionRepositoryIdentity(this.source, this.githubRepositoryId) {
    if (githubRepositoryId <= 0 || githubRepositoryId > 9007199254740991) {
      throw const FormatException('Invalid GitHub repository ID.');
    }
  }

  String get key => 'github:$githubRepositoryId';
  bool matches(ExtensionRepositoryIdentity other) =>
      githubRepositoryId == other.githubRepositoryId &&
      source.identity == other.source.identity;
}

/// Describes immutable, verified package identity. Constructing this model
/// does not verify downloaded bytes or grant execution/native permissions.
class ExtensionPackageIdentity {
  static final _commit = RegExp(r'^[0-9a-f]{40}$');
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static final _version = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,79}$');
  static final _permission = RegExp(r'^[a-z][a-z0-9.-]{0,63}$');

  final String version;
  final String commit;
  final String sha256;
  final int hostApi;
  final Set<String> requestedPermissions;

  ExtensionPackageIdentity({
    required this.version,
    required this.commit,
    required this.sha256,
    required this.hostApi,
    required Set<String> requestedPermissions,
  }) : requestedPermissions = Set.unmodifiable(requestedPermissions) {
    if (!_version.hasMatch(version) || !_commit.hasMatch(commit) ||
        !_hash.hasMatch(sha256) || hostApi < 1 || hostApi > 100000 ||
        requestedPermissions.length > 64 ||
        requestedPermissions.any((p) => !_permission.hasMatch(p))) {
      throw const FormatException('Invalid extension package identity.');
    }
  }

  bool matches(ExtensionPackageIdentity other) =>
      version == other.version && commit == other.commit &&
      sha256 == other.sha256 && hostApi == other.hostApi &&
      requestedPermissions.length == other.requestedPermissions.length &&
      requestedPermissions.containsAll(other.requestedPermissions);

  Map<String, dynamic> toJson() => {
    'version': version, 'commit': commit, 'sha256': sha256,
    'hostApi': hostApi, 'requestedPermissions': requestedPermissions.toList()..sort(),
  };

  factory ExtensionPackageIdentity.fromJson(Map<String, dynamic> json) =>
      ExtensionPackageIdentity(
        version: json['version'] as String,
        commit: json['commit'] as String,
        sha256: json['sha256'] as String,
        hostApi: json['hostApi'] as int,
        requestedPermissions: _readPermissions(json['requestedPermissions']),
      );
}

Set<String> _readPermissions(dynamic value) {
  if (value is! List || value.length > 64 ||
      value.any((v) => v is! String)) {
    throw const FormatException('Invalid permission list.');
  }
  final values = value.cast<String>().toSet();
  if (values.length != value.length ||
      values.any((p) => !ExtensionPackageIdentity._permission.hasMatch(p))) {
    throw const FormatException('Invalid or duplicate permission.');
  }
  return values;
}

/// Persistent metadata, separate from the package bytes and runtime grants.
/// An absent installed package is not an installed extension even if its
/// preferences and approved source are retained after uninstallation.
class ExtensionInventoryEntry {
  final ExtensionRepositoryIdentity repository;
  final ExtensionUpdateChannel channel;
  final bool enabled;
  final bool automaticUpdates;
  final bool sourceApproved;
  final Set<String> approvedPermissions;
  final ExtensionPackageIdentity? installed;
  final ExtensionPackageIdentity? previous;
  final DateTime? lastSuccessfulCheck;

  ExtensionInventoryEntry({
    required this.repository,
    this.channel = ExtensionUpdateChannel.stable,
    this.enabled = false,
    this.automaticUpdates = true,
    this.sourceApproved = false,
    Set<String> approvedPermissions = const {},
    this.installed,
    this.previous,
    this.lastSuccessfulCheck,
  }) : approvedPermissions = Set.unmodifiable(approvedPermissions) {
    if (approvedPermissions.length > 64 ||
        approvedPermissions.any((p) => !ExtensionPackageIdentity._permission.hasMatch(p)) ||
        (!sourceApproved && (approvedPermissions.isNotEmpty || installed != null || previous != null)) ||
        (installed == null && (enabled || previous != null)) ||
        (installed != null && !approvedPermissions.containsAll(installed!.requestedPermissions)) ||
        (previous != null && previous!.matches(installed!))) {
      throw const FormatException('Inconsistent extension inventory state.');
    }
  }

  bool updateDue(DateTime now) => ExtensionHostPolicy.updateDue(
    installed: installed != null,
    automaticUpdates: automaticUpdates,
    now: now,
    lastSuccessfulCheck: lastSuccessfulCheck,
  );

  bool needsApproval(ExtensionRepositoryIdentity candidateSource,
      ExtensionPackageIdentity candidate) => ExtensionHostPolicy.requiresApproval(
    previouslyApproved: sourceApproved,
    sameSource: repository.matches(candidateSource),
    previousPermissions: approvedPermissions,
    requestedPermissions: candidate.requestedPermissions,
  );

  /// Safe mode blocks optional execution, without altering preferences.
  /// The actual loader must independently verify the package and isolation.
  bool eligibleForRuntime({required bool safeMode, required int supportedHostApi}) =>
      !safeMode && enabled && sourceApproved && installed != null &&
      installed!.hostApi == supportedHostApi &&
      approvedPermissions.containsAll(installed!.requestedPermissions);

  bool get rollbackRequiresPermissionReview => previous != null &&
      !approvedPermissions.containsAll(previous!.requestedPermissions);

  Map<String, dynamic> toJson() => {
    'repositoryId': repository.githubRepositoryId,
    'repository': repository.source.identity,
    'channel': channel.name,
    'enabled': enabled,
    'automaticUpdates': automaticUpdates,
    'sourceApproved': sourceApproved,
    'approvedPermissions': approvedPermissions.toList()..sort(),
    'installed': installed?.toJson(),
    'previous': previous?.toJson(),
    'lastSuccessfulCheck': lastSuccessfulCheck?.toUtc().toIso8601String(),
  };

  factory ExtensionInventoryEntry.fromJson(Map<String, dynamic> json) {
    final source = json['repository'] as String;
    final canonical = ExtensionSource.fromGitHub('https://github.com/$source');
    if (source != canonical.identity) {
      throw const FormatException('Repository identity is not canonical.');
    }
    ExtensionPackageIdentity? readPackage(dynamic value) =>
        value == null ? null : ExtensionPackageIdentity.fromJson(
          Map<String, dynamic>.from(value as Map),
        );
    final timestamp = json['lastSuccessfulCheck'];
    return ExtensionInventoryEntry(
      repository: ExtensionRepositoryIdentity(canonical, json['repositoryId'] as int),
      channel: ExtensionUpdateChannel.values.byName(json['channel'] as String),
      enabled: json['enabled'] as bool,
      automaticUpdates: json['automaticUpdates'] as bool,
      sourceApproved: json['sourceApproved'] as bool,
      approvedPermissions: _readPermissions(json['approvedPermissions']),
      installed: readPackage(json['installed']),
      previous: readPackage(json['previous']),
      lastSuccessfulCheck: timestamp == null ? null : DateTime.parse(timestamp as String).toUtc(),
    );
  }
}

/// An inventory snapshot has bounded metadata and unique repository identity.
/// It cannot be used as an official support registry or as a native API grant.
class ExtensionInventory {
  static const maxEntries = 128;
  final List<ExtensionInventoryEntry> entries;

  ExtensionInventory(Iterable<ExtensionInventoryEntry> entries)
      : entries = List.unmodifiable(entries.take(maxEntries + 1)) {
    if (this.entries.length > maxEntries ||
        this.entries.map((e) => e.repository.key).toSet().length != this.entries.length ||
        this.entries.map((e) => e.repository.source.identity).toSet().length != this.entries.length) {
      throw const FormatException('Extension inventory too large or duplicate repository.');
    }
  }

  Iterable<ExtensionInventoryEntry> due(DateTime now) =>
      entries.where((e) => e.updateDue(now));

  Map<String, dynamic> toJson() => {
    'schemaVersion': 1, 'entries': entries.map((e) => e.toJson()).toList(),
  };

  factory ExtensionInventory.fromJson(Map<String, dynamic> json) {
    final values = json['entries'];
    if (json['schemaVersion'] != 1 || values is! List || values.length > maxEntries) {
      throw const FormatException('Invalid extension inventory schema.');
    }
    return ExtensionInventory(values.map((value) => ExtensionInventoryEntry.fromJson(
      Map<String, dynamic>.from(value as Map),
    )));
  }
}
