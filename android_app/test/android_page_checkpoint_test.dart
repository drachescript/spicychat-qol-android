import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_page_checkpoint.dart';

void main() {
  test('restores an exact conversation and bounded scroll', () {
    final value = AndroidPageCheckpoint.create(
      'https://spicychat.ai/chat/bot-id/conversation-id', 432);
    expect(value, isNotNull);
    final restored = AndroidPageCheckpoint.decode(value!.encode());
    expect(restored?.route, value.route);
    expect(restored?.scrollY, 432);
  });

  test('rejects unsafe or ambiguous routes and malformed checkpoints', () {
    for (final route in [
      'http://spicychat.ai/chats',
      'https://example.com/chats',
      'https://spicychat.ai/chat/bot-id',
      'https://spicychat.ai/chats?token=secret',
      'https://spicychat.ai/auth/callback',
    ]) {
      expect(AndroidPageCheckpoint.create(route, 0), isNull);
    }
    expect(AndroidPageCheckpoint.decode('invalid'), isNull);
    expect(AndroidPageCheckpoint.create('https://spicychat.ai/chats', double.nan), isNull);
  });
}
