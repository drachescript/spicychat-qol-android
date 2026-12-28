import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../services/extension_host_policy.dart';
import '../services/extension_inventory_store.dart';
import '../services/extension_inventory.dart';
import '../services/extension_runtime.dart';
import '../services/extension_package_store.dart';
import '../services/extension_package_staging.dart';
import '../services/extension_update_discovery.dart';
import '../services/extension_repository_reader.dart';
import '../services/official_extension_catalogue.dart';
import '../services/official_extension_registry.dart';

/// Native package management. Verified code runs only in the separate
/// standalone runtime, never in the installed legacy QoL WebView.
class ExtensionManagerScreen extends StatefulWidget {
  const ExtensionManagerScreen({super.key});
  @override
  State<ExtensionManagerScreen> createState() => _ExtensionManagerScreenState();
}

class _ExtensionManagerScreenState extends State<ExtensionManagerScreen> {
  OfficialExtensionCatalogue? _catalogue;
  ExtensionCatalogueSnapshot? _snapshot;
  StoredExtensionInventory? _inventory;
  bool _busy = true;
  bool _safeMode = false;
  ExtensionPackageStore? _store;
  String? _error;
  String? _inventoryError;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final base = await getApplicationSupportDirectory();
      final root = Directory('${base.path}/optional-extensions');
      final service = OfficialExtensionCatalogue(root);
      _store = ExtensionPackageStore(root);
      _safeMode = await ExtensionRuntime.safeMode();
      _catalogue = service;
      try {
        final inventory = await ExtensionInventoryStore(root).load();
        if (mounted) setState(() => _inventory = inventory);
      } catch (_) {
        if (mounted) {
          setState(
            () => _inventoryError =
                'Inventory unavailable. Existing data was not reset.',
          );
        }
      }
      final value = await service.cached();
      if (mounted) setState(() => _snapshot = value);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Catalogue cache unavailable. No data was replaced.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final catalogue = _catalogue;
    if (_busy || catalogue == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = await catalogue.refresh();
      if (mounted) setState(() => _snapshot = value);
    } catch (_) {
      if (mounted) {
        setState(() {
          final previous = _snapshot;
          if (previous != null) {
            _snapshot = ExtensionCatalogueSnapshot(
              previous.registry,
              previous.checkedAt,
              fresh: false,
            );
          }
          _error =
              'Could not verify a current catalogue. Last valid data was retained.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _inspectRepository() async {
    var input = '';
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Inspect a GitHub repository'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Repository inspection only. No code will be downloaded or executed.',
            ),
            TextField(
              onChanged: (value) => input = value,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                hintText: 'https://github.com/owner/repository',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, input),
            child: const Text('Inspect'),
          ),
        ],
      ),
    );
    if (!mounted || url == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final identity = await ExtensionRepositoryReader.verify(
        ExtensionSource.fromGitHub(url),
      );
      if (!mounted) return;
      final exact = _snapshot?.registry.findExact(identity);
      final related =
          _snapshot?.registry.entries.any(
            (e) =>
                e.repository.githubRepositoryId ==
                    identity.githubRepositoryId ||
                e.repository.source.identity == identity.source.identity,
          ) ??
          false;
      final message = exact != null
          ? 'Listed in the catalogue: ${exact.name}. Current status: ${_status(exact.status)}. Catalogue listing does not grant permissions.'
          : related
          ? 'Repository identity conflicts with the catalogue. Installation must be blocked pending review.'
          : ExtensionHostPolicy.unofficialWarning;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(identity.source.identity),
          content: Text(
            'GitHub repository ID: ${identity.githubRepositoryId}\n\n$message\n\nNo package has been installed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not verify repository identity. Check the URL or try later.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String text, String action) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(child: Text(text)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _transaction(Future<void> Function() work) async {
    if (_busy || _store == null || _inventory == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
      final value = await _store!.inventory.load();
      if (mounted) setState(() => _inventory = value);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Operation failed verification or could not be saved. No automatic retry; reload inventory before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _safe(bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ExtensionRuntime.setSafeMode(value);
      if (mounted) setState(() => _safeMode = value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Safe mode preference could not be saved.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _automatic(ExtensionInventoryEntry entry, bool value) =>
      _transaction(() async {
        await _store!.setAutomaticUpdates(
          expected: _inventory!,
          repository: entry.repository,
          enabled: value,
        );
      });

  Future<void> _selectEnabled(
    ExtensionInventoryEntry entry,
    bool value,
  ) => _transaction(() async {
    if (value &&
        !await _confirm(
          'Enable verified package?',
          'This code can inspect and modify the shared SpicyChat page and use ordinary website network APIs. Only enable trusted projects. No privileged native APIs are granted. Applies on restart.',
          'Enable',
        )) {
      return;
    }
    await ExtensionRuntime.enable(_store!, _inventory!, entry, value);
  });

  Future<void> _uninstall(
    ExtensionInventoryEntry entry,
  ) => _transaction(() async {
    if (!await _confirm(
      'Uninstall package?',
      'Code activation and approval will be removed. Local package data is retained.',
      'Uninstall',
    )) {
      return;
    }
    await _store!.uninstall(
      expected: _inventory!,
      repository: entry.repository,
    );
  });

  Future<void> _rollback(
    ExtensionInventoryEntry entry,
  ) => _transaction(() async {
    final previous = entry.previous;
    if (previous == null ||
        !await _confirm(
          'Roll back package?',
          'Restore disabled package ${previous.version} at ${previous.commit}. Exact manifest: ${previous.sha256}',
          'Roll back',
        )) {
      return;
    }
    await _store!.rollbackDisabled(
      expected: _inventory!,
      repository: entry.repository,
      approvedCandidate: previous,
      hostApi: ExtensionRuntime.hostApi,
      supportedPermissions: ExtensionRuntime.supportedPermissions,
    );
  });

  Future<void> _installPinned({ExtensionInventoryEntry? existing}) async {
    var url = existing == null
        ? ''
        : 'https://github.com/${existing.repository.source.identity}';
    var commit = '';
    var channel = existing?.channel ?? ExtensionUpdateChannel.main;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: const Text('Install commit-pinned package'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  onChanged: (v) => url = v,
                  enabled: existing == null,
                  decoration: InputDecoration(
                    labelText: existing == null ? 'GitHub repository URL' : url,
                  ),
                ),
                TextField(
                  onChanged: (v) => commit = v.trim(),
                  decoration: const InputDecoration(
                    labelText: 'Exact 40-character commit SHA',
                  ),
                ),
                DropdownButton<ExtensionUpdateChannel>(
                  value: channel,
                  onChanged: (v) {
                    if (v != null) change(() => channel = v);
                  },
                  items: [
                    for (final v in ExtensionUpdateChannel.values)
                      DropdownMenuItem(value: v, child: Text(v.name)),
                  ],
                ),
                const Text(
                  'Requires android-extension.json; browser-only packages cannot execute.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Review'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accepted != true) return;
    await _transaction(() async {
      if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(commit)) {
        throw const FormatException('Exact commit required');
      }
      final repository = await ExtensionRepositoryReader.verify(
        ExtensionSource.fromGitHub(url),
      );
      final raw = await ExtensionRepositoryReader.readPublicGithub(
        Uri.https(
          'raw.githubusercontent.com',
          '/${repository.source.identity}/$commit/android-extension.json',
        ),
        maxBytes: 256 * 1024,
      );
      await _reviewInstall(repository, commit, raw, channel);
    });
  }

  Future<void> _reviewInstall(
    ExtensionRepositoryIdentity repository,
    String commit,
    List<int> raw,
    ExtensionUpdateChannel channel,
  ) async {
    final catalogue = await _catalogue!.refresh();
    final sdk = await ExtensionRuntime.androidSdk();
    if (sdk <= 0) throw StateError('Android SDK unavailable');
    final manifest = ExtensionPackageManifest.parse(
      raw,
      repository: repository,
      commit: commit,
      expectedManifestSha256: sha256.convert(raw).toString(),
      supportedHostApi: ExtensionRuntime.hostApi,
      supportedPermissions: ExtensionRuntime.supportedPermissions,
    );
    final listed = catalogue.registry.findExact(repository);
    if (!await _confirm(
      'Approve exact package?',
      '${repository.source.identity} · ${manifest.identity.version}\nCommit: $commit\nManifest SHA-256: ${manifest.identity.sha256}\n'
          '${manifest.files.length} verified files · No native permissions\n\n'
          '${listed == null ? ExtensionHostPolicy.unofficialWarning : "Catalogue-listed package; code still has access to the shared website DOM."}\n\n'
          'Install disabled; enabling requires a separate action.',
      'Install disabled',
    )) {
      return;
    }
    final store = _store!;
    final staged = await ExtensionPackageStager(store.stagingRoot).stage(
      rawManifest: raw,
      repository: repository,
      commit: commit,
      manifestSha256: manifest.identity.sha256,
      hostApi: ExtensionRuntime.hostApi,
      supportedPermissions: ExtensionRuntime.supportedPermissions,
      readFile: ExtensionPackageStager.githubReader(repository, commit),
      verifyIdentity: () => ExtensionRepositoryReader.verify(repository.source),
      isCurrent: () => mounted,
    );
    if (!mounted) return;
    await store.installDisabled(
      expected: _inventory!,
      staged: staged,
      approvedCandidate: manifest.identity,
      verifiedRepository: repository,
      freshCatalogue: await _catalogue!.refresh(),
      channel: channel,
      hostApi: ExtensionRuntime.hostApi,
      androidSdk: sdk,
      supportedPermissions: ExtensionRuntime.supportedPermissions,
      acknowledgedUnofficial: listed == null,
      now: DateTime.now().toUtc(),
    );
  }

  Future<void> _checkUpdate(
    ExtensionInventoryEntry entry,
  ) => _transaction(() async {
    final catalogue = await _catalogue!.refresh();
    final update = await ExtensionUpdateDiscovery().discover(
      entry: entry,
      catalogue: catalogue,
      hostApi: ExtensionRuntime.hostApi,
      androidSdk: await ExtensionRuntime.androidSdk(),
      supportedPermissions: ExtensionRuntime.supportedPermissions,
      isCurrent: () => mounted,
    );
    if (update == null) {
      if (mounted) {
        setState(
          () => _error = 'No different package found on the selected channel.',
        );
      }
      return;
    }
    final identity = update.manifest.identity;
    final raw = await ExtensionRepositoryReader.readPublicGithub(
      Uri.https(
        'raw.githubusercontent.com',
        '/${entry.repository.source.identity}/${identity.commit}/android-extension.json',
      ),
      maxBytes: 256 * 1024,
    );
    if (sha256.convert(raw).toString() != identity.sha256) {
      throw StateError('Discovered manifest changed');
    }
    await _reviewInstall(entry.repository, identity.commit, raw, entry.channel);
  });

  static String _status(OfficialExtensionStatus status) => switch (status) {
    OfficialExtensionStatus.planned => 'Planned',
    OfficialExtensionStatus.supported => 'Supported in catalogue',
    OfficialExtensionStatus.temporarilyUnavailable => 'Temporarily unavailable',
    OfficialExtensionStatus.discontinued => 'Discontinued',
  };

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(title: const Text('Extensions & Add-ons')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Optional native packages run in isolated JavaScript worlds, with no privileged native permissions. Changes apply on restart. Existing QoL data is unchanged.',
          ),
          const SizedBox(height: 16),
          if (_busy) const LinearProgressIndicator(),
          if (_inventoryError != null) Text(_inventoryError!),
          if (_error != null) Text(_error!),
          if (_inventory != null)
            Text(
              'Managed inventory entries: ${_inventory!.inventory.entries.length}',
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy || _catalogue == null ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh official catalogue'),
          ),
          if (snapshot == null)
            const Text(
              'No cached catalogue. Refresh to retrieve the website registry.',
            )
          else ...[
            Text(
              'Registry revision ${snapshot.registry.revision} — ${snapshot.fresh ? 'Verified this session' : 'Cached; not freshly verified'}',
            ),
            Text('Last checked: ${snapshot.checkedAt.toLocal()}'),
            for (final entry in snapshot.registry.entries)
              Card(
                child: ListTile(
                  title: Text(entry.name),
                  subtitle: Text(
                    '${entry.support == OfficialExtensionSupport.official ? 'Official' : 'Approved collaborator'} · ${_status(entry.status)}\n${entry.description}\n${entry.repository.source.identity}',
                  ),
                  isThreeLine: true,
                ),
              ),
          ],
          const SizedBox(height: 16),
          SwitchListTile(
            title: const Text('Extension safe mode'),
            subtitle: const Text('Disable all optional execution on restart.'),
            value: _safeMode,
            onChanged: _busy ? null : _safe,
          ),
          for (final entry
              in _inventory?.inventory.entries ?? <ExtensionInventoryEntry>[])
            if (entry.installed != null)
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: Text(entry.repository.source.identity),
                      subtitle: Text(
                        '${entry.installed!.version} · ${entry.channel.name}',
                      ),
                      value: entry.enabled,
                      onChanged: _busy ? null : (v) => _selectEnabled(entry, v),
                    ),
                    SwitchListTile(
                      title: const Text('Check for updates automatically'),
                      subtitle: Text(
                        entry.lastSuccessfulCheck == null
                            ? 'Foreground checks only; never auto-installs.'
                            : 'Checked ${entry.lastSuccessfulCheck!.toLocal()}',
                      ),
                      value: entry.automaticUpdates,
                      onChanged: _busy ? null : (v) => _automatic(entry, v),
                    ),
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _checkUpdate(entry),
                          child: const Text('Check update'),
                        ),
                        TextButton(
                          onPressed: _busy || entry.previous == null
                              ? null
                              : () => _rollback(entry),
                          child: const Text('Rollback'),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _uninstall(entry),
                          child: const Text('Uninstall'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          FilledButton(
            onPressed: _busy || _inventory == null
                ? null
                : () => _installPinned(),
            child: const Text('Install commit-pinned package'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : _inspectRepository,
            child: const Text('Inspect custom GitHub repository'),
          ),
          const SizedBox(height: 8),
          const Text(ExtensionHostPolicy.unofficialWarning),
        ],
      ),
    );
  }
}
