import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/extension_scoped_storage.dart';

void main() {
  test('separate repository identities retain independent bounded data', () async {
    final root = await Directory.systemTemp.createTemp('scoped-extension-');
    ExtensionScopedStorage store(String name, int id) => ExtensionScopedStorage(root,
      ExtensionRepositoryIdentity(ExtensionSource.fromGitHub('https://github.com/$name'),id));
    try {
      final qol=store('drachescript/qol',1);
      final toolkit=store('onyxmizuna/toolkit',2);
      final empty=await qol.load();
      final saved=await qol.replace({'sameKey':'qol'},expected:empty);
      await toolkit.replace({'sameKey':'toolkit'},expected:await toolkit.load());
      expect((await qol.load()).values['sameKey'],'qol');
      expect((await toolkit.load()).values['sameKey'],'toolkit');
      expect((await store('other/qol',1).load()).values,isEmpty);
      await expectLater(qol.replace({'sameKey':'stale'},expected:empty),throwsStateError);
      await expectLater(qol.replace({'tooLarge':List.filled(1048577,'x').join()},expected:saved),throwsFormatException);
      expect((await qol.load()).values['sameKey'],'qol');
    } finally { await root.delete(recursive:true); }
  });
}
