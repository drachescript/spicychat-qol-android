// A durable admitted Cloud Sync mutation. No credentials or chat text.
// Values are compared in the existing storage contract's JSON representation.
import 'dart:convert';

class AndroidCloudTransaction {
  static const key = 'qolAndroidCloudTransactionV1';
  static const maxChars = 24000000;
  static const allowedKeys = <String>{'blockedBots','favoriteBots','laterBots',
    'notInterestedBots','openedChats','qolSyncListLedgerV1',
    'dsSettingV1:blockedBotIds','dsSettingV1:blockedBotNames','dsSettingsIndexV1'};
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;
  AndroidCloudTransaction(this.before, this.after) {
    if (after.isEmpty || before.length != after.length ||
        after.keys.any((key) => !allowedKeys.contains(key) || !before.containsKey(key)) ||
        after.values.any((value) => value == null)) {
      throw const FormatException('Invalid cloud transaction');
    }
  }
  static AndroidCloudTransaction decode(String raw) {
    if (raw.length > maxChars) throw const FormatException('Cloud journal too large');
    final envelope = jsonDecode(raw);
    if (envelope is! Map || envelope['version'] != 1 ||
        envelope['before'] is! Map || envelope['after'] is! Map) {
      throw const FormatException('Invalid cloud journal');
    }
    return AndroidCloudTransaction(Map<String,dynamic>.from(envelope['before'] as Map),
        Map<String,dynamic>.from(envelope['after'] as Map));
  }
  String encode() {
    final raw = jsonEncode({'version':1,'before':before,'after':after});
    if (raw.length > maxChars) throw const FormatException('Cloud transaction too large');
    return raw;
  }
  bool canRecover(Map<String,dynamic> current) => after.keys.every((key) {
    if (!current.containsKey(key)) return false;
    final value = jsonEncode(current[key]);
    return value == jsonEncode(before[key]) || value == jsonEncode(after[key]);
  });
}
