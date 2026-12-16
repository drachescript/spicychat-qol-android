import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/screens/android_cog_position_picker.dart';
import 'package:spicychat_qol_app/services/android_ui_service.dart';

void main() {
  for (final inset in [24.0, 48.0]) {
    testWidgets('cog sheet scrolls above navigation inset $inset', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 360);
      tester.view.padding = FakeViewPadding(bottom: inset);
      tester.view.viewPadding = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      String? selected;
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(body: Builder(builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              selected = await showAndroidCogPositionPicker(context,
                selectedPosition: AndroidUiService.bottomRight);
            },
            child: const Text('Open'),
          ),
        ))),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final last = find.byKey(const ValueKey('android-cog-position-bottomLeft'));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(360 - inset + 0.5));
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(selected, AndroidUiService.bottomLeft);
      expect(tester.takeException(), isNull);
    });
  }
}
