import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'standalone_my_chatbot_edit.dart';
import 'standalone_chat_essentials.dart';

/// Lightweight built-ins for the standalone preview. Exact selectors come
/// from reviewed QoL 0.3.27 chat-topbar.js. No timers, observers or bridges.
class StandaloneFeatures {
  static const key = 'android.dev.standaloneFeatures';
  final bool enabled;
  final bool hidePersonaPill;
  final bool hideReplyRating;
  final bool showMyChatbotEdit;
  final bool showChatEdit;
  final bool manualChatRecovery;

  const StandaloneFeatures({this.enabled=false, this.hidePersonaPill=false,
    this.hideReplyRating=false, this.showMyChatbotEdit=false, this.showChatEdit=false,
    this.manualChatRecovery=false});

  StandaloneFeatures copyWith({bool? enabled,bool? hidePersonaPill,bool? hideReplyRating,bool? showMyChatbotEdit,bool? showChatEdit,bool? manualChatRecovery}) =>
      StandaloneFeatures(enabled:enabled??this.enabled,
          hidePersonaPill:hidePersonaPill??this.hidePersonaPill,
          hideReplyRating:hideReplyRating??this.hideReplyRating,
          showMyChatbotEdit:showMyChatbotEdit??this.showMyChatbotEdit,
          showChatEdit:showChatEdit??this.showChatEdit,
          manualChatRecovery:manualChatRecovery??this.manualChatRecovery);

  static Future<StandaloneFeatures> load() async {
    final prefs=await SharedPreferences.getInstance();
    final text=prefs.getString(key);
    if(text==null)return const StandaloneFeatures();
    final value=jsonDecode(text);
    if(value is! Map || value['schemaVersion']!=1 ||
        value['enabled'] is! bool || value['hidePersonaPill'] is! bool ||
        value['hideReplyRating'] is! bool ||
        (value.containsKey('showMyChatbotEdit') && value['showMyChatbotEdit'] is! bool) ||
        (value.containsKey('showChatEdit') && value['showChatEdit'] is! bool) ||
        (value.containsKey('manualChatRecovery') && value['manualChatRecovery'] is! bool)){
      throw const FormatException('Invalid standalone feature preference');
    }
    return StandaloneFeatures(enabled:value['enabled'] as bool,
        hidePersonaPill:value['hidePersonaPill'] as bool,
        hideReplyRating:value['hideReplyRating'] as bool,
        showMyChatbotEdit:value['showMyChatbotEdit'] == true,
        showChatEdit:value['showChatEdit'] == true,
        manualChatRecovery:value['manualChatRecovery'] == true);
  }

  Future<void> save() async {
    final prefs=await SharedPreferences.getInstance();
    if(!await prefs.setString(key,jsonEncode({
      'schemaVersion':1,'enabled':enabled,'hidePersonaPill':hidePersonaPill,
      'showMyChatbotEdit':showMyChatbotEdit,
      'showChatEdit':showChatEdit,'manualChatRecovery':manualChatRecovery,
      'hideReplyRating':hideReplyRating,
    })))throw StateError('Could not persist standalone features');
  }

  String get css {
    if(!enabled)return '';
    final rules=<String>[];
    if(hidePersonaPill)rules.add(
        '[data-testid="ChatHeroPersonaPill-Button"] { display: none !important; }');
    if(hideReplyRating)rules.add('''
[data-testid="ChatMessageList"] [data-testid="ReplyActionRow"] button[data-testid="ReplyActionRow-RateButton"],
[data-testid="ChatMessageList"] [data-testid="ReplyActionRow-Actions"] > [data-testid="ActionGlow"]:has(> button[data-testid="ReplyActionRow-RateButton"]):not(:has(> button:not([data-testid="ReplyActionRow-RateButton"]))) {
  display: none !important;
}''');
    return rules.join('\n');
  }

  String? get quickEditScript => enabled && showMyChatbotEdit
      ? standaloneMyChatbotEditScript : null;

  String? get chatEssentialsScript => enabled && (showChatEdit || manualChatRecovery)
      ? '$standaloneChatEssentialsScript($showChatEdit,$manualChatRecovery);' : null;

  String? get documentScript {
    final style=css;
    final scripts = <String>[
      if (quickEditScript case final script?) script,
      if (chatEssentialsScript case final script?) script,
    ];
    if(style.isEmpty)return scripts.isEmpty ? null : scripts.join('\n');
    final cssScript = '''(() => {
      if (window.top !== window || location.protocol !== 'https:' ||
          !(location.hostname === 'spicychat.ai' || location.hostname.endsWith('.spicychat.ai'))) return;
      const apply = () => {
        if (document.getElementById('ds-android-standalone-style')) return;
        const parent = document.head || document.documentElement;
        if (!parent) return;
        const node = document.createElement('style');
        node.id = 'ds-android-standalone-style';
        node.textContent = ${jsonEncode(style)};
        parent.appendChild(node);
      };
      if (document.head || document.documentElement) apply();
      else document.addEventListener('DOMContentLoaded', apply, {once:true});
    })();''';
    return [cssScript, ...scripts].join('\n');
  }
}
