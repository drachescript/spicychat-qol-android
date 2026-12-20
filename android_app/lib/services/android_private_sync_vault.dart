import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'settings_service.dart';

/// Restricted Android-owned cryptographic operations. Never return keys.
class AndroidPrivateSyncVault {
  static Future<Map<String, dynamic>> request(
    dynamic input, SettingsService settings, String? accountId,
    bool Function() current,
  ) async {
    const denied = <String,dynamic>{'ok': false, 'error': 'private-vault-unavailable'};
    try {
      if (!current() || accountId == null || input is! String || input.length > 52000) return denied;
      final decoded = jsonDecode(input);
      if (decoded is! Map || decoded['id'] is! String) return denied;
      final id = decoded['id'] as String;
      final parts = jsonDecode(id.startsWith('for-you:') ? id.substring(8) : id);
      if (parts is! List || parts.length != 3 || parts.any((v) => v is! String)) return denied;
      final canonical = RegExp(r'^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$').hasMatch(accountId) ? accountId.toLowerCase() : accountId;
      final scope = sha256.convert(utf8.encode('dsq-your-stats-native-account-v1:$canonical')).toString();
      final state = (await settings.storageGet(['qolSyncStateV1']))['qolSyncStateV1'];
      if (!current() || state is! Map || parts[0] != state['accountId'] || parts[1] != state['deviceId'] || parts[2] != scope) return denied;
      final result = await const MethodChannel('uk.drache.spicychatqol/app_info').invokeMapMethod<String,dynamic>('privateSyncVault', Map<String,dynamic>.from(decoded));
      return current() ? result ?? denied : denied;
    } catch (_) { return denied; }
  }
}
