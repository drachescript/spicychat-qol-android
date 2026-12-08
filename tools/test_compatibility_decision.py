import copy,tempfile,unittest
from pathlib import Path
from compatibility_decision import BASE,decide,record
class Decisions(unittest.TestCase):
    def setUp(self):
        self.e=dict(tag=BASE['qolTag'],commit=BASE['qolCommit'],assets=BASE['assets'].copy(),releaseId=1)
        self.p=dict(tag=self.e['tag'],commit=self.e['commit'],releaseId=1,assets=[dict(asset=k,sha256=v[7:],sourceComparisons=[dict(path='core.js',identical=True)]) for k,v in self.e['assets'].items() if k.endswith('.zip')])
    def test_exact_replay(self):
        d=decide(self.e,self.p);self.assertEqual(d['classification'],'A');self.assertIs(d['apkRequired'],False);self.assertFalse(d['runtimeApproved']);self.assertFalse(d['publicationAllowed'])
    def test_unknown_source(self):
        self.e['commit']=self.p['commit']='a'*40;self.assertEqual(decide(self.e,self.p)['classification'],'D')
    def test_rebuilt_archive(self):
        k=self.p['assets'][0]['asset'];self.e['assets'][k]='sha256:'+'b'*64;self.p['assets'][0]['sha256']='b'*64
        self.assertEqual(decide(self.e,self.p)['classification'],'D')
    def test_unverified(self):
        for change in ([],[dict(self.p['assets'][0],sourceComparisons=[])], [dict(self.p['assets'][0],sourceComparisons=[dict(identical=False)]),self.p['assets'][1]]):
            self.assertEqual(decide(self.e,dict(self.p,assets=change))['classification'],'D')
    def test_bridge(self):self.assertEqual(decide(self.e,self.p,['Native bridge upgrade required'])['classification'],'C')
    def test_duplicate_conflict(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=decide(self.e,self.p);p=Path(tmp);a,new=record(p,self.e,d);self.assertTrue(new);b,new=record(p,self.e,d);self.assertEqual(a,b);self.assertFalse(new)
            with self.assertRaises(ValueError):record(p,self.e,dict(d,classification='D'))
            changed=copy.deepcopy(self.e);changed['commit']='c'*40
            self.assertNotEqual(record(p,changed,d)[0],a)
if __name__=='__main__':unittest.main()
