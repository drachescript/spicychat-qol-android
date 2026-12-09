import unittest
from review_stable_qol import manifest_issues,candidate_patch
class ReviewTests(unittest.TestCase):
    def test_protocol(self):
        self.assertEqual(manifest_issues({}),[])
        self.assertIn('Native bridge upgrade required',manifest_issues({'androidCompatibility':{'minBridgeVersion':2}}))
        self.assertIn('Malformed native feature requirements',manifest_issues({'androidCompatibility':{'requiredNativeFeatures':None}}))
        self.assertIn('Unknown compatibility fields',manifest_issues({'androidCompatibility':{'unknown':1}}))
    def test_main_world(self):
        self.assertTrue(manifest_issues({'content_scripts':[{'world':'MAIN','js':['unknown.js']}]}))
    def test_exact_registry_patch(self):
        # Historical candidate-generator contract, independent of the live APK registry.
        names=('privateStorage','multiWebView','retainedStorage','openedLifecycle',
               'localFeatures','reportLinks','reportSettings','legacyChangelog',
               'lazySettings','settingsNavigation','exportCurrent')
        src='class AndroidCompatibilityRegistry {\n' + ''.join(
            "  static const "+name+" = <String>{'0.3.18', '0.3.19'};\n" for name in names) + '}\n'
        patch=candidate_patch(src,'0.3.19','0.3.20')
        self.assertIsNotNone(patch)
        self.assertEqual(sum(x.startswith('+  static const ') for x in patch.splitlines()),11)
        self.assertIsNone(candidate_patch(src,'0.3.19','0.3.21'))
        self.assertIsNone(candidate_patch(src.replace('static const privateStorage','static const renamed'),'0.3.19','0.3.20'))
        mixed=src.replace("static const privateStorage = <String>{'0.3.18', '0.3.19'};",
                          "static const privateStorage = <String>{'0.3.18', '0.3.19', '0.3.20'};")
        self.assertIsNone(candidate_patch(mixed,'0.3.19','0.3.20'))
        admitted=src.replace("'0.3.19'};", "'0.3.19', '0.3.20'};")
        self.assertIsNone(candidate_patch(admitted,'0.3.19','0.3.20'))
if __name__=='__main__':unittest.main()
