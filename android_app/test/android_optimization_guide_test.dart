import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_optimization_guide.dart';

void main() {
  const message = {'type': 'DS_CHARACTER_OPTIMIZATION_GUIDE_FETCH'};
  const raw = '{"schemaVersion":1,"contract":"spicychat-character-optimization-guide-v1","guideVersion":1}';
  test('exact public guide endpoint and supported editor routes only', () {
    expect(AndroidOptimizationGuide.endpoint.toString(),
        'https://spicychatarchive.drache.uk/data/character-optimization-guide.json');
    for (final path in ['/chatbot/create', '/en/chatbot/edit/abc', '/personas/edit/abc', '/persona/create', '/lorebooks/abc/edit']) {
      expect(AndroidOptimizationGuide.allows(Uri.parse('https://spicychat.ai$path'), message), isTrue);
    }
    for (final url in ['https://spicychat.ai/chat/abc', 'https://spicychat.ai/persona', 'https://spicychat.ai/chatbot/editor', 'http://spicychat.ai/chatbot/edit', 'https://spicychat.ai.evil.test/chatbot/edit', 'https://spicychat.ai:444/chatbot/edit', 'https://user@spicychat.ai/chatbot/edit']) {
      expect(AndroidOptimizationGuide.allows(Uri.parse(url), message), isFalse);
    }
    expect(AndroidOptimizationGuide.allows(Uri.parse('https://spicychat.ai/chatbot/edit'), {...message, 'url': 'https://example.org'}), isFalse);
  });
  test('preserves valid UTF-8 bytes and rejects invalid schema or encoding', () async {
    final bytes = utf8.encode(raw);
    expect(await AndroidOptimizationGuide.readBounded(Stream.fromIterable([bytes.sublist(0, 9), bytes.sublist(9)])), raw);
    await expectLater(AndroidOptimizationGuide.readBounded(Stream.value(utf8.encode('{}'))), throwsFormatException);
    await expectLater(AndroidOptimizationGuide.readBounded(Stream.value([255])), throwsFormatException);
  });
  test('rejects oversized declared and streamed responses', () async {
    await expectLater(AndroidOptimizationGuide.readBounded(const Stream<List<int>>.empty(), declaredLength: AndroidOptimizationGuide.maxBytes + 1), throwsFormatException);
    await expectLater(AndroidOptimizationGuide.readBounded(Stream.fromIterable([List<int>.filled(AndroidOptimizationGuide.maxBytes, 32), [32]])), throwsFormatException);
  });
}
