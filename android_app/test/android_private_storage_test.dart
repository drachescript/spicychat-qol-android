import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_private_storage.dart';

void main() {
  const bot = '12345678-1234-1234-1234-123456789abc';
  const conversation = 'abcdef12-1234-1234-1234-123456789abc';
  const message = {'characterId': bot, 'conversationId': conversation};
  test('matches only exact trusted saved conversation', () {
    expect(AndroidPrivateStorage.matchesChat(Uri.parse('https://spicychat.ai/chat/$bot/$conversation'), message), isTrue);
    expect(AndroidPrivateStorage.matchesChat(Uri.parse('https://www.spicychat.ai/en/chat/$bot/$conversation?foo=bar'), message), isTrue);
    expect(AndroidPrivateStorage.matchesChat(Uri.parse('https://spicychat.ai/en-us/chat/$bot/$conversation'), message), isTrue);
    for (final url in [
      'https://spicychat.ai/chat/$bot',
      'https://spicychat.ai/chat/$bot/$bot',
      'https://spicychat.ai/chat/$bot/$conversation/extra',
      'http://spicychat.ai/chat/$bot/$conversation',
      'https://spicychat.ai.evil.test/chat/$bot/$conversation',
      'https://spicychat.ai:8443/chat/$bot/$conversation',
      'https://user@spicychat.ai/chat/$bot/$conversation',
    ]) {
      expect(AndroidPrivateStorage.matchesChat(Uri.parse(url), message), isFalse);
    }
  });
  test('only reviewed releases share the private storage contract', () {
    expect(AndroidPrivateStorage.supportsVersion('0.3.3'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.4'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.5'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.6'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.7'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.8'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.9'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.10'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.11'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.12'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.13'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.14'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.15'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.16'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.17'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.18'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.19'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.20'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.21'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.22'), isTrue);
    expect(AndroidPrivateStorage.supportsVersion('0.3.23'), isTrue);
    for (final version in ['0.3.2', '0.3.24', '0.3.50', 'v0.3.5', '']) {
      expect(AndroidPrivateStorage.supportsVersion(version), isFalse);
    }
  });
  test('0.3.5 proceeds to the same scope validation as earlier releases', () async {
    final invalid = await AndroidPrivateStorage.request(
      {'type': 'DS_CHAT_EXPORT_CHECKPOINT'},
      url: 'https://spicychat.ai/chat/invalid', version: '0.3.5',
    );
    expect(invalid, contains('Invalid private storage scope'));
  });
  test('0.3.6 proceeds to the same scope validation', () async {
    final invalid = await AndroidPrivateStorage.request(
      {'type': 'DS_CHAT_EXPORT_CHECKPOINT'},
      url: 'https://spicychat.ai/chat/invalid', version: '0.3.6',
    );
    expect(invalid, contains('Invalid private storage scope'));
  });
  test('0.3.7 still rejects an invalid conversation scope', () async {
    final invalid = await AndroidPrivateStorage.request(
      {'type': 'DS_CHAT_EXPORT_CHECKPOINT'},
      url: 'https://spicychat.ai/chat/invalid', version: '0.3.7',
    );
    expect(invalid, contains('Invalid private storage scope'));
  });
  test('0.3.23 still rejects an invalid conversation scope', () async {
    final invalid = await AndroidPrivateStorage.request(
      {'type': 'DS_CHAT_EXPORT_CHECKPOINT'},
      url: 'https://spicychat.ai/chat/invalid', version: '0.3.23',
    );
    expect(invalid, contains('Invalid private storage scope'));
  });
  test('unknown QoL versions and invalid settings action fail before native request', () async {
    final incompatible = await AndroidPrivateStorage.request({'type': 'DS_GENERATION_QUOTA_RESEARCH'}, url: 'https://spicychat.ai', version: '0.3.24');
    expect(incompatible, contains('requires reviewed QoL'));
    final invalid = await AndroidPrivateStorage.request({'type': 'DS_GENERATION_QUOTA_RESEARCH'}, url: '', version: '0.3.3', settings: true);
    expect(invalid, contains('Invalid Settings operation'));
  });
}
