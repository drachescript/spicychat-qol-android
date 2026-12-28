import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'extension_host_policy.dart';
import 'extension_inventory.dart';

enum OfficialExtensionSupport { official, approvedCollaborator }
enum OfficialExtensionStatus { planned, supported, temporarilyUnavailable, discontinued }

/// Catalogue metadata only. Parsing does not authenticate a response, grant
/// execution or permissions, or authorize an extension download.
class OfficialExtensionEntry {
  final String id;
  final String name;
  final String description;
  final ExtensionRepositoryIdentity repository;
  final Uri sourceUrl;
  final OfficialExtensionSupport support;
  final OfficialExtensionStatus status;
  final Set<ExtensionUpdateChannel> installationChannels;
  final Set<ExtensionUpdateChannel> updateChannels;
  final Set<int> validatedHostApis;
  final int? minimumAndroidSdk;

  OfficialExtensionEntry._({
    required this.id,
    required this.name,
    required this.description,
    required this.repository,
    required this.sourceUrl,
    required this.support,
    required this.status,
    required Set<ExtensionUpdateChannel> installationChannels,
    required Set<ExtensionUpdateChannel> updateChannels,
    required Set<int> validatedHostApis,
    required this.minimumAndroidSdk,
  }) : installationChannels = Set.unmodifiable(installationChannels),
       updateChannels = Set.unmodifiable(updateChannels),
       validatedHostApis = Set.unmodifiable(validatedHostApis);

  /// Pure compatibility predicate, NOT admission. The caller must separately
  /// authenticate the fresh registry, obtain verified GitHub identity, verify
  /// the package and enforce explicit installation/permission policy.
  bool matchesManagedCompatibility({
    required ExtensionRepositoryIdentity verifiedRepository,
    required ExtensionUpdateChannel channel,
    required int hostApi,
    required int androidSdk,
    required bool updating,
  }) => status == OfficialExtensionStatus.supported &&
      repository.matches(verifiedRepository) &&
      validatedHostApis.contains(hostApi) &&
      minimumAndroidSdk != null &&
      androidSdk >= minimumAndroidSdk! &&
      (updating ? updateChannels : installationChannels).contains(channel);
}

class OfficialExtensionRegistry {
  static const maxBytes = 256 * 1024;
  static const maxEntries = 128;
  static const maintainer = 'DragonScript/DragonGRaf';
  final int revision;
  final String contentSha256;
  final List<OfficialExtensionEntry> entries;

  OfficialExtensionRegistry._(this.revision, this.contentSha256,
      List<OfficialExtensionEntry> entries) : entries = List.unmodifiable(entries);

  factory OfficialExtensionRegistry.parse(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Registry response exceeds size bounds.');
    }
    final root = _object(decodeStrictExtensionJson(bytes), const {
      'schemaVersion', 'registryRevision', 'maintainer', 'extensions',
    });
    if (root['schemaVersion'] is! int || root['schemaVersion'] != 1 ||
        root['maintainer'] != maintainer) {
      throw const FormatException('Unsupported registry schema or maintainer.');
    }
    final revision = _integer(root['registryRevision'], 9007199254740991);
    final records = root['extensions'];
    if (records is! List || records.length > maxEntries) {
      throw const FormatException('Invalid registry entry list.');
    }
    final ids = <String>{}, repos = <String>{}, repoIds = <int>{};
    final entries = <OfficialExtensionEntry>[];
    for (final value in records) {
      final row = _object(value, const {
        'id', 'name', 'description', 'repository', 'repositoryId', 'sourceUrl',
        'support', 'status', 'optional', 'installationChannels', 'updateChannels',
        'androidHostCompatibility',
      });
      final id = _text(row['id'], 80);
      if (!_matches(RegExp(r'[a-z0-9][a-z0-9.-]{0,79}'), id)) {
        throw const FormatException('Invalid catalogue ID.');
      }
      final canonical = _text(row['repository'], 201);
      final url = _text(row['sourceUrl'], 220);
      if (!_matches(RegExp(r'[a-z0-9_.-]{1,100}/[a-z0-9_.-]{1,100}'), canonical) ||
          !_matches(RegExp(r'https://github\.com/[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}'), url)) {
        throw const FormatException('Invalid catalogue repository URL.');
      }
      final source = ExtensionSource.fromGitHub(url);
      if (source.identity != canonical || row['optional'] != true) {
        throw const FormatException('Repository mismatch or nonoptional extension.');
      }
      final repository = ExtensionRepositoryIdentity(source,
          _integer(row['repositoryId'], 9007199254740991));
      if (!ids.add(id) || !repos.add(canonical) ||
          !repoIds.add(repository.githubRepositoryId)) {
        throw const FormatException('Duplicate catalogue identity.');
      }
      final support = switch (row['support']) {
        'official' => OfficialExtensionSupport.official,
        'approved-collaborator' => OfficialExtensionSupport.approvedCollaborator,
        _ => throw const FormatException('Invalid extension support classification.'),
      };
      final status = switch (row['status']) {
        'planned' => OfficialExtensionStatus.planned,
        'supported' => OfficialExtensionStatus.supported,
        'temporarily-unavailable' => OfficialExtensionStatus.temporarilyUnavailable,
        'discontinued' => OfficialExtensionStatus.discontinued,
        _ => throw const FormatException('Invalid extension support status.'),
      };
      final install = _channels(row['installationChannels']);
      final update = _channels(row['updateChannels']);
      final compatibility = _object(row['androidHostCompatibility'], const {
        'validatedHostApis', 'minimumAndroidSdk',
      });
      final apis = compatibility['validatedHostApis'];
      if (apis is! List || apis.length > 100000) {
        throw const FormatException('Invalid validated host API list.');
      }
      final hostApis = <int>{};
      for (final api in apis) {
        if (!hostApis.add(_integer(api, 100000))) {
          throw const FormatException('Duplicate validated host API.');
        }
      }
      final minSdk = compatibility['minimumAndroidSdk'] == null
          ? null : _integer(compatibility['minimumAndroidSdk'], 9007199254740991);
      if (status == OfficialExtensionStatus.supported &&
          (install.isEmpty || update.isEmpty || hostApis.isEmpty || minSdk == null)) {
        throw const FormatException('Supported extension has unverified compatibility.');
      }
      entries.add(OfficialExtensionEntry._(
        id: id, name: _text(row['name'], 120),
        description: _text(row['description'], 1000),
        repository: repository, sourceUrl: Uri.parse(url),
        support: support, status: status, installationChannels: install,
        updateChannels: update, validatedHostApis: hostApis, minimumAndroidSdk: minSdk,
      ));
    }
    return OfficialExtensionRegistry._(revision, sha256.convert(bytes).toString(), entries);
  }

  /// Require a revision bump for ANY byte change, including formatting.
  void requireNonConflictingSuccessor(OfficialExtensionRegistry previous) {
    if (revision < previous.revision ||
        (revision == previous.revision && contentSha256 != previous.contentSha256)) {
      throw const FormatException('Registry rollback or conflicting revision.');
    }
  }

  OfficialExtensionEntry? findExact(ExtensionRepositoryIdentity identity) {
    for (final entry in entries) {
      if (entry.repository.matches(identity)) return entry;
    }
    return null;
  }
}

Map<String, dynamic> _object(dynamic value, Set<String> keys) {
  if (value is! Map<String, dynamic> || value.length != keys.length ||
      !value.keys.every(keys.contains)) {
    throw const FormatException('Unknown or missing registry object fields.');
  }
  return value;
}

String _text(dynamic value, int max) {
  if (value is! String || value.trim().isEmpty || value.runes.length > max) {
    throw const FormatException('Invalid registry text.');
  }
  return value;
}

bool _matches(RegExp pattern, String value) =>
    pattern.matchAsPrefix(value)?.end == value.length;

int _integer(dynamic value, int max) {
  if (value is! int || value < 1 || value > max) {
    throw const FormatException('Invalid registry integer.');
  }
  return value;
}

Set<ExtensionUpdateChannel> _channels(dynamic value) {
  if (value is! List || value.length > ExtensionUpdateChannel.values.length) {
    throw const FormatException('Invalid registry channels.');
  }
  final result = <ExtensionUpdateChannel>{};
  for (final item in value) {
    final channel = switch (item) {
      'stable' => ExtensionUpdateChannel.stable,
      'prerelease' => ExtensionUpdateChannel.prerelease,
      'main' => ExtensionUpdateChannel.main,
      _ => throw const FormatException('Unknown registry channel.'),
    };
    if (!result.add(channel)) {
      throw const FormatException('Duplicate registry channel.');
    }
  }
  return result;
}

/// Shared strict decoder for extension metadata, not script execution.
dynamic decodeStrictExtensionJson(List<int> bytes) {
  if (bytes.isEmpty || bytes.length > OfficialExtensionRegistry.maxBytes) {
    throw const FormatException('Extension metadata exceeds size bounds.');
  }
  return _RegistryJsonReader(utf8.decode(bytes)).read();
}

/// Bounded JSON grammar reader. Ordinary jsonDecode discards duplicate
/// object keys before a reviver sees them. Decode individual string/number
/// tokens with the standard library; detect duplicates at every object level.
class _RegistryJsonReader {
  final String source;
  int _at = 0;
  static final _number = RegExp(r'-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?');
  _RegistryJsonReader(this.source);

  Never _invalid() => throw const FormatException('Invalid or excessively nested registry JSON.');

  void _space() {
    while (_at < source.length &&
        const {32, 9, 10, 13}.contains(source.codeUnitAt(_at))) {
      _at++;
    }
  }

  bool _take(int code) {
    _space();
    if (_at < source.length && source.codeUnitAt(_at) == code) {
      _at++;
      return true;
    }
    return false;
  }

  String _string() {
    _space();
    if (_at >= source.length || source.codeUnitAt(_at) != 34) _invalid();
    final start = _at++;
    while (_at < source.length) {
      final c = source.codeUnitAt(_at++);
      if (c == 34) return jsonDecode(source.substring(start, _at)) as String;
      if (c == 92) {
        if (_at >= source.length) _invalid();
        _at++;
      } else if (c < 32) {
        _invalid();
      }
    }
    _invalid();
  }

  dynamic _value(int depth) {
    if (depth > 16) _invalid();
    _space();
    if (_at >= source.length) _invalid();
    if (_take(123)) {
      final object = <String, dynamic>{};
      if (_take(125)) return object;
      do {
        final key = _string();
        if (object.containsKey(key)) {
          throw const FormatException('Duplicate registry JSON key.');
        }
        if (!_take(58)) _invalid();
        object[key] = _value(depth + 1);
        if (_take(125)) return object;
      } while (_take(44));
      _invalid();
    }
    if (_take(91)) {
      final list = <dynamic>[];
      if (_take(93)) return list;
      do {
        list.add(_value(depth + 1));
        if (_take(93)) return list;
      } while (_take(44));
      _invalid();
    }
    if (source.codeUnitAt(_at) == 34) return _string();
    for (final entry in const {'true': true, 'false': false, 'null': null}.entries) {
      if (source.startsWith(entry.key, _at)) {
        _at += entry.key.length;
        return entry.value;
      }
    }
    final match = _number.matchAsPrefix(source, _at);
    if (match == null) _invalid();
    _at = match.end;
    final value = jsonDecode(match.group(0)!);
    if (value is num && !value.isFinite) _invalid();
    return value;
  }

  dynamic read() {
    final result = _value(0);
    _space();
    if (_at != source.length) _invalid();
    return result;
  }
}
