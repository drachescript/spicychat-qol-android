import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_compatibility_registry.dart';
void main() {
  test('exact legacy admission parity and unknown versions rejected', () {
    expect(AndroidCompatibilityRegistry.privateStorage, equals(<String>{'0.3.3', '0.3.4', '0.3.5', '0.3.6', '0.3.7', '0.3.8', '0.3.9', '0.3.10', '0.3.11', '0.3.12', '0.3.13', '0.3.14', '0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23'}));
    for (final v in ['', '0.3.24', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.privateStorage.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.multiWebView, equals(<String>{'0.3.9', '0.3.10', '0.3.11', '0.3.12', '0.3.13', '0.3.14', '0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.multiWebView.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.retainedStorage, equals(<String>{'0.3.10', '0.3.11', '0.3.12', '0.3.13', '0.3.14', '0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.retainedStorage.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.openedLifecycle, equals(<String>{'0.3.13', '0.3.14', '0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.openedLifecycle.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.localFeatures, equals(<String>{'0.3.14', '0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.localFeatures.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.reportLinks, equals(<String>{'0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.reportLinks.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.reportSettings, equals(<String>{'0.3.15', '0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.reportSettings.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.legacyChangelog, equals(<String>{'0.3.16', '0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22', '0.3.23', '0.3.24', '0.3.25', '0.3.26', '0.3.27', '0.3.28', '0.3.29', '0.3.30', '0.3.31', '0.3.32', '0.3.33', '0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}));
    for (final v in ['', '0.3.39', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.legacyChangelog.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.lazySettings, equals(<String>{'0.3.17', '0.3.18', '0.3.19', '0.3.20', '0.3.21', '0.3.22'}));
    for (final v in ['', '0.3.23', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.lazySettings.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.settingsNavigation, equals(<String>{'0.3.18', '0.3.19'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.settingsNavigation.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportCheckpoint, equals(<String>{'0.3.3', '0.3.4', '0.3.5'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportCheckpoint.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportImageLinks, equals(<String>{'0.3.6', '0.3.7', '0.3.8'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportImageLinks.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportGroupSpeakers, equals(<String>{'0.3.9'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportGroupSpeakers.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportForeground, equals(<String>{'0.3.10', '0.3.11', '0.3.12', '0.3.13'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportForeground.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportRulebook, equals(<String>{'0.3.14', '0.3.15', '0.3.16'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportRulebook.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportCurrent, equals(<String>{'0.3.17', '0.3.18', '0.3.19'}));
    for (final v in ['', '0.3.20', '0.3.99', 'v0.3.19', '0.3.019', '1.0.0']) { expect(AndroidCompatibilityRegistry.exportCurrent.contains(v), isFalse); }
    expect(AndroidCompatibilityRegistry.exportRecovery, equals(<String>{'0.3.20', '0.3.21', '0.3.22', '0.3.23'}));
    expect(AndroidCompatibilityRegistry.settingsNavigationCurrent, equals(<String>{'0.3.20', '0.3.21', '0.3.22'}));
    expect(AndroidCompatibilityRegistry.lazySettings.contains('0.3.23'), isFalse);
    expect(AndroidCompatibilityRegistry.settingsNavigationCurrent.contains('0.3.23'), isFalse);
    for (final v in ['', '0.3.19', '0.3.24', '0.3.99']) {
      expect(AndroidCompatibilityRegistry.exportRecovery.contains(v), isFalse);
      expect(AndroidCompatibilityRegistry.settingsNavigationCurrent.contains(v), isFalse);
    }
  });
}
