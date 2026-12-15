import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/standalone_features.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('master switch disables all built-in website modifications',() async {
    SharedPreferences.setMockInitialValues({'legacy-qol-data':'keep'});
    final defaults=await StandaloneFeatures.load();
    expect(defaults.documentScript,isNull);
    final selected=defaults.copyWith(enabled:true,hidePersonaPill:true,hideReplyRating:true);
    expect(selected.css,contains('ChatHeroPersonaPill-Button'));
    expect(selected.css,contains('ReplyActionRow-RateButton'));
    expect(selected.documentScript,contains('location.hostname'));
    expect(selected.documentScript,isNot(contains('MutationObserver')));
    expect(selected.copyWith(enabled:false).documentScript,isNull);
    await selected.save();
    expect((await StandaloneFeatures.load()).css,selected.css);
    expect((await SharedPreferences.getInstance()).getString('legacy-qol-data'),'keep');
  });
  test('quick edit is opt-in and older preferences remain valid',() async {
    SharedPreferences.setMockInitialValues({
      StandaloneFeatures.key:
          '{"schemaVersion":1,"enabled":true,"hidePersonaPill":false,"hideReplyRating":false}',
    });
    final old = await StandaloneFeatures.load();
    expect(old.quickEditScript,isNull);
    final selected = old.copyWith(showMyChatbotEdit:true);
    expect(selected.documentScript,contains('/my-creations/chatbots'));
    expect(selected.documentScript,contains('/chatbot/edit/'));
    expect(selected.documentScript,contains('location.hostname'));
    expect(selected.documentScript,contains('observer?.disconnect()'));
    expect(selected.copyWith(enabled:false).documentScript,isNull);
    await selected.save();
    expect((await StandaloneFeatures.load()).showMyChatbotEdit,isTrue);
    final both = selected.copyWith(hidePersonaPill:true);
    expect(both.documentScript,contains('ChatHeroPersonaPill-Button'));
    expect(both.documentScript,contains('/chatbot/edit/'));
  });
}
