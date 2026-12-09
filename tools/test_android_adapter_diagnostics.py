import unittest
from diagnose_android_adapters import anchor_status,apply_exact,inspect_pairs,blob,compare_functions
class DiagnosticsTests(unittest.TestCase):
    def test_unique(self):
        self.assertEqual(anchor_status('old','new','old'),'unique')
        self.assertEqual(apply_exact('old',[('old','new')]),'new')
    def test_missing_duplicate_and_already_adapted(self):
        for source,status in [('missing','missing'),('old old','ambiguous'),('new','replacement-already-present'),('new old','ambiguous')]:
            self.assertEqual(anchor_status('old','new',source),status if source!='new old' else 'ambiguous')
            with self.assertRaises(ValueError):apply_exact(source,[('old','new')])
    def test_replacement_contains_anchor(self):
        self.assertEqual(anchor_status('old','old guard','old guard'),'replacement-already-present')
        self.assertEqual(anchor_status('old','old guard','old'),'unique')
    def test_atomic(self):
        with self.assertRaises(ValueError):apply_exact('one',[('one','two'),('absent','four')])
    def test_hash_newline(self):
        self.assertEqual(blob('a\r\nb'),blob('a\nb'))
    def test_ast_context(self):
        p=[('return 1','return 2')]
        r=compare_functions('function x(){return 1}','function x(){return 1} const y=4;',p)
        self.assertTrue(r['candidate']['parsed'])
        self.assertEqual(r['baseline']['anchors'][0]['contexts'][0]['sha256'],r['candidate']['anchors'][0]['contexts'][0]['sha256'])
        s=compare_functions('function x(){return 1}','function x(){let y=1;return 1}',p)
        self.assertNotEqual(s['baseline']['anchors'][0]['contexts'][0]['sha256'],s['candidate']['anchors'][0]['contexts'][0]['sha256'])
        self.assertFalse(compare_functions('function x(){return 1}','function x(',p)['candidate']['parsed'])
if __name__=='__main__':unittest.main()
