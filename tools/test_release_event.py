import copy,unittest
from verify_release_event import validate
from replay_compatibility_patches import prepare
class EventTests(unittest.TestCase):
    def setUp(self):
        tag='v0.3.19';self.sha='a'*40
        assets={n:'sha256:'+'b'*64 for n in ['SHA256SUMS.txt',f'spicychat-qol-{tag}-chrome.zip',f'spicychat-qol-{tag}-firefox.zip']}
        self.p=dict(schema='qol-stable-release/v1',repository='drachescript/spicychat-qol-extension',tag=tag,commit=self.sha,releaseId=1,assets=assets.copy())
        self.r=dict(id=1,draft=False,prerelease=False,tag_name=tag,assets=[dict(name=n,digest=d) for n,d in assets.items()])
    def test_replay_key(self):
        a=validate(self.p,self.r,self.sha);self.assertEqual(a,validate(self.p,self.r,self.sha));self.assertFalse(a['approved'])
    def test_reject_payload(self):
        for update in (dict(approved=True),dict(repository='other/repo'),dict(tag='dev-build'),dict(tag='v0.3.019'),dict(releaseId=True),dict(commit='c'*40)):
            with self.assertRaises(ValueError):validate(dict(self.p,**update),self.r,self.sha)
    def test_draft_and_prerelease(self):
        for f in ('draft','prerelease'):
            with self.assertRaises(ValueError):validate(self.p,dict(self.r,**{f:True}),self.sha)
    def test_changed_assets(self):
        r=copy.deepcopy(self.r);r['assets'][0]['digest']='sha256:'+'c'*64
        with self.assertRaises(ValueError):validate(self.p,r,self.sha)
        p=copy.deepcopy(self.p);p['assets'][r['assets'][0]['name']]=r['assets'][0]['digest']
        self.assertNotEqual(validate(p,r,self.sha)['eventKey'],validate(self.p,self.r,self.sha)['eventKey'])
    def test_general_version(self):
        self.assertEqual(prepare("{'0.3.15', '0.3.16'}",'0.3.16','0.3.17'),("{'0.3.15', '0.3.16', '0.3.17'}",1))
        with self.assertRaises(ValueError):prepare('x','0.3.16','0.3.19')
if __name__=='__main__':unittest.main()
