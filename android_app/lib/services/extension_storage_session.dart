import 'extension_inventory.dart';
import 'extension_package_store.dart';
import 'extension_scoped_storage.dart';

/// Native-only storage session. Nothing in this class is a JavaScript bridge.
/// An isolated runtime adapter must provide an independently authenticated
/// document-lifetime predicate before using it. Page-provided IDs, tokens,
/// origins and script globals are NOT valid identity evidence.
class ExtensionStorageSession {
  final ExtensionPackageStore _packages;
  final ExtensionRepositoryIdentity _repository;
  final ExtensionPackageIdentity _identity;
  final int _hostApi;
  final bool Function() _contextCurrent;
  final bool Function() _safeMode;
  final ExtensionScopedStorage _storage;
  bool _revoked = false;
  bool _busy = false;

  ExtensionStorageSession._(this._packages,this._repository,this._identity,
      this._hostApi,this._contextCurrent,this._safeMode)
      : _storage = ExtensionScopedStorage(_packages.root,_repository);

  static Future<ExtensionStorageSession> open({
    required ExtensionPackageStore packages,
    required ExtensionRepositoryIdentity repository,
    required ExtensionPackageIdentity identity,
    required int hostApi,
    required Set<String> supportedPermissions,
    required bool Function() authenticatedContextCurrent,
    required bool Function() safeMode,
  }) async {
    final session = ExtensionStorageSession._(packages,repository,identity,hostApi,
        authenticatedContextCurrent,safeMode);
    await session._admit();
    await packages.verifyInstalled(repository,identity,hostApi:hostApi,
        supportedPermissions:supportedPermissions);
    await session._admit();
    return session;
  }

  void revoke() { _revoked = true; }

  void _live() {
    if (_revoked || !_contextCurrent() || _safeMode()) {
      throw StateError('Extension execution context no longer authorized');
    }
  }

  Future<void> _admit() async {
    _live();
    final snapshot = await _packages.inventory.load();
    _live();
    final matches = snapshot.inventory.entries.where((e) => e.repository.matches(_repository));
    if (matches.length != 1) throw StateError('Extension is no longer installed');
    final entry = matches.single;
    if (!entry.eligibleForRuntime(safeMode:_safeMode(),supportedHostApi:_hostApi) ||
        entry.installed?.matches(_identity) != true ||
        !entry.approvedPermissions.contains('storage.local') ||
        !_identity.requestedPermissions.contains('storage.local')) {
      throw StateError('Storage permission denied for current package');
    }
  }

  Future<T> _operation<T>(Future<T> Function() work) async {
    if (_busy) throw StateError('Storage session already has an admitted operation');
    _busy = true;
    try {
      await _admit();
      return await work();
    } finally { _busy = false; }
  }

  Future<ExtensionStorageSnapshot> read() => _operation(() async {
    final result = await _storage.load();
    await _admit();
    return result;
  });

  Future<ExtensionStorageSnapshot> replace(Map<String,dynamic> values,
      {required ExtensionStorageSnapshot expected}) => _operation(() async {
    // No retry or speculative replay. A mutation already admitted may finish
    // even if its context disappears during the atomic disk transaction.
    // The adapter must not deliver a reply into a stale execution context.
    _live();
    return _storage.replace(values,expected:expected);
  });
}
