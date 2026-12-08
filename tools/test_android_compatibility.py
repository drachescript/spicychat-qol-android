import unittest
from pathlib import Path
from audit_android_compatibility import classification, manifest_contract, core_probe, ROOT, blob

class CompatibilityTests(unittest.TestCase):
    def classify(self, **overrides):
        inputs=dict(issues=[],changed=[],mismatches=[],version_changed=False,identity_verified=True)
        inputs.update(overrides)
        return classification(**inputs)
    def test_reference(self): self.assertEqual(self.classify(),'A')
    def test_version_only(self): self.assertEqual(self.classify(version_changed=True),'B')
    def test_native_upgrade(self): self.assertEqual(self.classify(issues=manifest_contract({'androidCompatibility':{'minBridgeVersion':2}})),'C')
    def test_unknown_contract(self): self.assertEqual(self.classify(issues=manifest_contract({'androidCompatibility':{'unknownProtocol':True}})),'D')
    def test_main_world(self): self.assertEqual(self.classify(issues=manifest_contract({'content_scripts':[{'world':'MAIN','js':['content/unknown.js']}]})),'C')
    def test_unverified_identity(self): self.assertEqual(self.classify(identity_verified=False),'D')
    def test_changed_source(self): self.assertEqual(self.classify(changed=['content/core.js']),'D')
    def test_hash_mismatch(self): self.assertEqual(self.classify(mismatches=['content/chat-export.js']),'D')
    def test_malformed(self):
        for value in (True,0,'1',None):
            self.assertTrue(manifest_contract({'androidCompatibility':{'minBridgeVersion':value}}))
    def test_unknown_required_feature(self):
        self.assertTrue(manifest_contract({'androidCompatibility':{'requiredNativeFeatures':['unknown']}}))
    def test_crlf(self): self.assertEqual(blob(b'a\r\nb'),blob(b'a\nb'))
    def test_actual_core_anchors(self):
        import re
        dart=(ROOT/'android_app/lib/services/js_bundle_service.dart').read_text()
        section=dart.split("if (file.endsWith('/core.js')) {",1)[1].split("if (file.endsWith('/main.js'))",1)[0]
        pairs=re.findall(r"\(r'''(.*?)''',\s*r'''(.*?)'''\)",section,re.S)
        source='\n'.join(a for a,b in pairs)
        self.assertTrue(core_probe(source,dart)['unique'])
        self.assertTrue(core_probe(source+'\n// unrelated',dart)['unique'])
        self.assertFalse(core_probe(source+'\n'+pairs[0][0],dart)['unique'])
        self.assertFalse(core_probe(source.replace(pairs[0][0],'changed',1),dart)['unique'])
        self.assertEqual(self.classify(changed=['content/core.js']),'D')

if __name__=='__main__': unittest.main()
