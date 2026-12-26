import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'extension_inventory.dart';
import 'extension_snapshot_store.dart';

class StoredExtensionInventory {
  final ExtensionInventory inventory;
  final String? revision;
  const StoredExtensionInventory(this.inventory, this.revision);
}

/// Does not migrate or grant runtime access to the existing bundled QoL.
class ExtensionInventoryStore {
  final ExtensionSnapshotStore _store;
  ExtensionInventoryStore(Directory root)
      : _store = ExtensionSnapshotStore(root, 'inventory');

  StoredExtensionInventory _decode(List<int>? data) {
    if (data == null) return StoredExtensionInventory(ExtensionInventory([]), null);
    final inventory = ExtensionInventory.fromJson(
        Map<String, dynamic>.from(jsonDecode(utf8.decode(data)) as Map));
    return StoredExtensionInventory(inventory, sha256.convert(data).toString());
  }

  Future<StoredExtensionInventory> load() async => _decode(await _store.read());

  Future<StoredExtensionInventory?> inspectPrevious() async {
    final previous = await _store.readPrevious();
    return previous == null ? null : _decode(previous);
  }

  Future<StoredExtensionInventory> save(ExtensionInventory inventory,
      {required StoredExtensionInventory expected}) async {
    final bytes = utf8.encode(jsonEncode(inventory.toJson()));
    // Roundtrip before persisting; the file is still metadata, not a grant.
    final result = _decode(bytes);
    await _store.replace(bytes, expectedSha256: expected.revision);
    return result;
  }
}
