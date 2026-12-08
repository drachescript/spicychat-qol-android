import unittest,io,zipfile
from prepare_review_patch import extend
from prepare_compatibility_adapters import prepare
from verify_qol_release import check_zip
class NegativeTests(unittest.TestCase):
    def test_gate_missing(self):
        with self.assertRaises(ValueError):extend('unrelated',1)
    def test_gate_duplicate(self):
        with self.assertRaises(ValueError):extend("{'0.3.18'} {'0.3.18'}",1)
    def test_gate_exact(self):self.assertEqual(extend("{'0.3.17', '0.3.18'}",1),"{'0.3.17', '0.3.18', '0.3.19'}")
    def test_missing_anchor(self):
        with self.assertRaises(ValueError):prepare('a',[('b','c')])
    def test_duplicate_anchor(self):
        with self.assertRaises(ValueError):prepare('aa',[('a','b')])
    def test_overlap(self):
        with self.assertRaises(ValueError):prepare('ab',[('ab','x'),('b','y')])
    def test_harmless_change(self):self.assertEqual(prepare('before ANCHOR after',[('ANCHOR','new')]),'before new after')
    def test_unsafe_archive(self):
        for name in ('../evil','/evil','a\\evil'):
            b=io.BytesIO()
            with zipfile.ZipFile(b,'w') as z:z.writestr(name,'bad')
            with self.assertRaises(ValueError):check_zip(b.getvalue(),'0.3.19',None)
    def test_wrong_version(self):
        b=io.BytesIO()
        with zipfile.ZipFile(b,'w') as z:z.writestr('manifest.json','{"version":"0.3.18"}')
        with self.assertRaises(ValueError):check_zip(b.getvalue(),'0.3.19',None)
if __name__=='__main__':unittest.main()
