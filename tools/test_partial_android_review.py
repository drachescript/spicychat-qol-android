import unittest
from prepare_partial_android_review import merge_three,extend_fingerprint
class PartialTests(unittest.TestCase):
    def test_clean_merge(self):
        text,n=merge_three('a\nb\nc\nd\ne\n','A\nb\nc\nd\ne\n','a\nb\nc\nd\nE\n')
        self.assertEqual(n,0);self.assertEqual(text,'A\nb\nc\nd\nE\n')
    def test_conflict(self):
        text,n=merge_three('a\nb\n','A\nb\n','B\nb\n')
        self.assertGreater(n,0);self.assertIn('<<<<<<< ANDROID_NATIVE',text);self.assertIn('||||||| REVIEWED_UPSTREAM',text)
    def test_identity(self):
        a='a'*40;b='b'*40
        f={'id':'shared-storage','selector':'/core.js'}
        dart="if (file.endsWith('/core.js')) {\n if (const {'"+a+"'}.contains(blob)) {} }\n    if (file.endsWith('/other.js')) {}"
        result=extend_fingerprint(dart,f,a,b)
        self.assertIn("'"+a+"', '"+b+"'",result)
        with self.assertRaises(ValueError):extend_fingerprint(result,f,a,b)
        with self.assertRaises(ValueError):extend_fingerprint(dart,f,a,'bad')
    def test_main_special_gate(self):
        a='a'*40;b='b'*40
        f={'id':'opened-and-account-lifecycle','selector':'/main.js'}
        dart="if (file.endsWith('/main.js')) {\n if (const {'"+a+"'}.contains(blob)) { if (blob == '"+a+"') {} } }\n    if (file.endsWith('/other.js')) {}"
        result=extend_fingerprint(dart,f,a,b);self.assertIn("blob == '"+a+"' || blob == '"+b+"'",result)
    def test_persona_guard_withheld(self):
        with self.assertRaises(ValueError):extend_fingerprint("if (file.endsWith('/core.js')) {}",{'id':'persona-history-settings','selector':'/core.js'},'a'*40,'b'*40)
if __name__=='__main__':unittest.main()
