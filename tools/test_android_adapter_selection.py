import unittest
from android_adapter_selection import REG,select_export,select_settings,shadow_reuse

class AdapterSelectionTests(unittest.TestCase):
    def test_every_registered_export_version(self):
        for r in REG['exportRules']:
            for v in r['versions']:
                self.assertEqual(select_export(v,r['source']),r['asset'])
                self.assertIsNone(select_export(v,'0'*40))
    def test_unknown_version_not_admitted(self):
        self.assertIsNone(select_export('0.3.19','f6ad7f16d062bc20af4f28b819a9866f1cc3d164'))
        self.assertIsNone(select_export('9.9.9','f6ad7f16d062bc20af4f28b819a9866f1cc3d164'))
    def test_cross_version_fingerprint_rejected(self):
        self.assertIsNone(select_export('0.3.4','f6ad7f16d062bc20af4f28b819a9866f1cc3d164'))
    def test_settings_version_and_fingerprints(self):
        for v in REG['settingsVersions']:
            s=next(s for s in REG['snapshots'] if s['version']==v)
            self.assertEqual(len(select_settings(v,s['files'])),4)
            files=dict(s['files']);files['settings/options-account-sync.js']='0'*40
            self.assertEqual(len(select_settings(v,files)),3)
        self.assertEqual(select_settings('0.3.19',REG['snapshots'][-1]['files']),{})
    def test_shadow_dependency_changes_block_reuse(self):
        ref=REG['snapshots'][5]['files'];candidate=REG['snapshots'][-1]['files']
        self.assertEqual(ref['content/chat-export.js'],candidate['content/chat-export.js'])
        self.assertEqual(shadow_reuse('export',ref,candidate,bridge=1,verified=True)['status'],'review')
        self.assertIn('content/core.js',shadow_reuse('export',ref,candidate,bridge=1,verified=True)['changedDependencies'])
    def test_no_runtime_authority(self):
        ref=REG['snapshots'][5]['files']
        for feature in ('export','settings'):
            result=shadow_reuse(feature,ref,ref,bridge=1,verified=True)
            self.assertFalse(result['runtimeApproved'])
            self.assertEqual(shadow_reuse(feature,ref,ref,bridge=2,verified=True)['status'],'blocked')
            self.assertEqual(shadow_reuse(feature,ref,ref,bridge=1,verified=False)['status'],'blocked')
            self.assertEqual(shadow_reuse(feature,ref,{},bridge=1,verified=True)['status'],'review')
    def test_unknown_feature(self):
        self.assertEqual(shadow_reuse('unknown',{}, {},bridge=1,verified=True)['status'],'blocked')
if __name__=='__main__':unittest.main()
