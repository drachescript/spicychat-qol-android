import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/extension_inventory_store.dart';
import 'package:spicychat_qol_app/services/official_extension_catalogue.dart';

void main() {
  late Directory root;
  final raw = File('test/fixtures/official_extension_registry.json').readAsBytesSync();
  setUp(() async { root = await Directory.systemTemp.createTemp('extension-store-'); });
  tearDown(() async { await root.delete(recursive: true); });

  test('inventory persists and stale compare-and-swap cannot overwrite', () async {
    final store = ExtensionInventoryStore(root);
    final initial = await store.load();
    expect(initial.revision, isNull);
    final saved = await store.save(ExtensionInventory([]), expected: initial);
    expect((await ExtensionInventoryStore(root).load()).revision, saved.revision);
    await expectLater(store.save(ExtensionInventory([]), expected: initial), throwsStateError);
    await store.save(ExtensionInventory([]), expected: saved);
    expect((await store.inspectPrevious())?.revision, saved.revision);
    await File('${root.path}/inventory.json').writeAsString('corrupt');
    await expectLater(store.load(), throwsFormatException);
    await expectLater(store.save(ExtensionInventory([]), expected: saved), throwsFormatException);
    expect((await store.inspectPrevious())?.revision, saved.revision);
  });

  test('registry cache accepts 304, rejects downgrade/conflict, preserves cache', () async {
    var reply = CatalogueReply(200, raw, etag: '"one"');
    String? sent;
    final service = OfficialExtensionCatalogue(root, transport: (etag) async {
      sent = etag;
      return reply;
    });
    expect(await service.cached(), isNull);
    final first = await service.refresh();
    expect(first.fresh, isTrue);
    expect(sent, isNull);
    expect((await service.cached())?.fresh, isFalse);
    reply = const CatalogueReply(304, []);
    expect((await service.refresh()).registry.revision, 1);
    expect(sent, '"one"');
    reply = CatalogueReply(200, [...raw, 32]);
    await expectLater(service.refresh(), throwsFormatException);
    expect((await service.cached())?.registry.contentSha256, first.registry.contentSha256);
    final data = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    data['registryRevision'] = 2;
    reply = CatalogueReply(200, utf8.encode(jsonEncode(data)));
    expect((await service.refresh()).registry.revision, 2);
    reply = CatalogueReply(200, raw);
    await expectLater(service.refresh(), throwsFormatException);
    expect((await OfficialExtensionCatalogue(root).cached())?.registry.revision, 2);
  });

  test('unexpected not-modified cannot create an empty cache', () async {
    final service = OfficialExtensionCatalogue(root,
        transport: (_) async => const CatalogueReply(304, []));
    await expectLater(service.refresh(), throwsFormatException);
    expect(await service.cached(), isNull);
  });
}
