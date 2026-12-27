import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_incoming_link.dart';
void main(){
  test('only supported SpicyChat HTTPS links',(){
    for(final p in ['/','/chats','/chat/a/b','/chatbot/a','/creator/@name','/lorebook/a','/rulebook/a']){
      expect(AndroidIncomingLink.parse('https://spicychat.ai$p'),isNotNull);
    }
    for(final raw in ['http://spicychat.ai/chat/a','https://spicychat.ai.evil.com/chat/a','https://evil.com@spicychat.ai/chat/a','https://spicychat.ai:443/chat/a','https://spicychat.ai/auth/callback','https://spicychat.ai/chat/a?token=x','https://spicychat.ai/chat/a#token','https://spicychat.ai/chat/%2F','javascript:alert(1)']){
      expect(AndroidIncomingLink.parse(raw),isNull,reason:raw);
    }
  });
}
