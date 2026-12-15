import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../services/extension_host_policy.dart';
import '../services/extension_inventory_store.dart';
import '../services/extension_repository_reader.dart';
import '../services/official_extension_catalogue.dart';
import '../services/official_extension_registry.dart';

/// Native, route-owned catalogue preview. No WebView, package execution,
/// automatic refresh, or modification to the existing QoL installation.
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
      _catalogue = service;
      try {
        final inventory = await ExtensionInventoryStore(root).load();
        if (mounted) setState(() => _inventory = inventory);
      } catch (_) {
        if (mounted) setState(() => _inventoryError =
            'Inventory unavailable. Existing data was not reset.');
      }
      final value = await service.cached();
      if (mounted) setState(() => _snapshot = value);
    } catch (_) {
      if (mounted) setState(() => _error = 'Catalogue cache unavailable. No data was replaced.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final catalogue = _catalogue;
    if (_busy || catalogue == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final value = await catalogue.refresh();
      if (mounted) setState(() => _snapshot = value);
    } catch (_) {
      if (mounted) {
        setState(() {
          final previous = _snapshot;
          if (previous != null) {
            _snapshot = ExtensionCatalogueSnapshot(previous.registry, previous.checkedAt, fresh: false);
          }
          _error = 'Could not verify a current catalogue. Last valid data was retained.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _inspectRepository() async {
    final input = TextEditingController();
    String? url;
    try {
      url = await showDialog<String>(context: context, builder: (dialogContext) => AlertDialog(
        title: const Text('Inspect a GitHub repository'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Repository inspection only. No code will be downloaded or executed.'),
          TextField(controller: input, keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://github.com/owner/repository')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, input.text), child: const Text('Inspect')),
        ],
      ));
    } finally { input.dispose(); }
    if (!mounted || url == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final identity = await ExtensionRepositoryReader.verify(ExtensionSource.fromGitHub(url));
      if (!mounted) return;
      final exact = _snapshot?.registry.findExact(identity);
      final related = _snapshot?.registry.entries.any((e) =>
          e.repository.githubRepositoryId == identity.githubRepositoryId ||
          e.repository.source.identity == identity.source.identity) ?? false;
      final message = exact != null
          ? 'Listed in the catalogue: ${exact.name}. Current status: ${_status(exact.status)}. Catalogue listing does not grant permissions.'
          : related ? 'Repository identity conflicts with the catalogue. Installation must be blocked pending review.'
          : ExtensionHostPolicy.unofficialWarning;
      await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
        title: Text(identity.source.identity),
        content: Text('GitHub repository ID: ${identity.githubRepositoryId}\n\n$message\n\nNo package has been installed.'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
      ));
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not verify repository identity. Check the URL or try later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Development preview — catalogue and identity inspection only. '
            'The existing QoL installation and settings are unchanged. '
            'Optional package installation and runtime support are not available yet.'),
        const SizedBox(height: 16),
        if (_busy) const LinearProgressIndicator(),
        if (_inventoryError != null) Text(_inventoryError!),
        if (_error != null) Text(_error!),
        if (_inventory != null) Text('Managed inventory entries: ${_inventory!.inventory.entries.length}'),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: _busy || _catalogue == null ? null : _refresh,
            icon: const Icon(Icons.refresh), label: const Text('Refresh official catalogue')),
        if (snapshot == null)
          const Text('No cached catalogue. Refresh to retrieve the website registry.')
        else ...[
          Text('Registry revision ${snapshot.registry.revision} — ${snapshot.fresh ? 'Verified this session' : 'Cached; not freshly verified'}'),
          Text('Last checked: ${snapshot.checkedAt.toLocal()}'),
          for (final entry in snapshot.registry.entries)
            Card(child: ListTile(
              title: Text(entry.name),
              subtitle: Text('${entry.support == OfficialExtensionSupport.official ? 'Official' : 'Approved collaborator'} · ${_status(entry.status)}\n${entry.description}\n${entry.repository.source.identity}'),
              isThreeLine: true,
            )),
        ],
        const SizedBox(height: 16),
        OutlinedButton(onPressed: _busy ? null : _inspectRepository,
            child: const Text('Inspect custom GitHub repository')),
        const SizedBox(height: 8),
        const Text(ExtensionHostPolicy.unofficialWarning),
      ]),
    );
  }
}
