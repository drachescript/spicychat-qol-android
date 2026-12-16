import 'package:flutter/material.dart';
import '../services/android_ui_service.dart';

/// Native positioning picker. Safe-area and scrolling are independent of QoL.
Future<String?> showAndroidCogPositionPicker(BuildContext context,
    {required String selectedPosition}) {
  return showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: const Color(0xFF1A1A2E),
    builder: (sheetContext) => SafeArea(
      top: false,
      maintainBottomViewPadding: true,
      minimum: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Move Android cog',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              subtitle: Text('Choose where the native QoL button should sit.',
                style: TextStyle(color: Colors.white60)),
            ),
            RadioGroup<String>(
              groupValue: selectedPosition,
              onChanged: (next) {
                if (next != null && AndroidUiService.allowedPositions.contains(next)) {
                  Navigator.of(sheetContext).pop(next);
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final value in AndroidUiService.allowedPositions)
                    RadioListTile<String>(
                      key: ValueKey('android-cog-position-$value'),
                      value: value,
                      title: Text(AndroidUiService.labelFor(value),
                        style: const TextStyle(color: Colors.white)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
