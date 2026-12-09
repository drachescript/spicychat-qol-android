import copy,unittest
from review_baseline_refresh import validate,ANDROID,STEPS
class RefreshTests(unittest.TestCase):
    def setUp(self):
        self.r={'schema':'android-reviewed-baseline-receipt/v1','android':{'tag':'v0.1.74','commit':'a'*40,'apkDigest':'sha256:'+'b'*64,'runId':1,'releaseId':2,'versionCode':152},'qol':{'tag':'v0.3.20','commit':'c'*40,'releaseId':3,'assets':{'SHA256SUMS.txt':'sha256:'+'d'*64,'spicychat-qol-v0.3.20-chrome.zip':'sha256:'+'e'*64,'spicychat-qol-v0.3.20-firefox.zip':'sha256:'+'f'*64}},'runtimeApproved':False,'deviceCertified':False}
        self.run={'id':1,'head_sha':'a'*40,'name':'Android Stable Release','head_branch':'main','conclusion':'success','status':'completed','repository':{'full_name':ANDROID},'head_repository':{'full_name':ANDROID},'path':'.github/workflows/android-release.yml','event':'workflow_run'}
        self.jobs=[{'name':'release','conclusion':'success','steps':[{'name':s,'conclusion':'success'} for s in STEPS|{'Publish new GitHub Release'}]}]
        self.rel={'id':2,'tag_name':'v0.1.74','draft':False,'prerelease':False,'assets':[{'name':'SpicyChat-QOL-Android-v0.1.74.apk','digest':'sha256:'+'b'*64}]}
        self.update={'tag':'v0.1.74','sha256':'b'*64,'versionCode':152,'versionName':'0.1.74'}
        paths=['content/core.js','content/main.js','content/chat-export.js','content/on-demand-modules.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js']
        self.pr={'tag':'v0.3.20','commit':'c'*40,'releaseId':3,'assets':[{'asset':k,'sha256':v[7:],'sourceComparisons':[{'path':p,'identical':True} for p in paths]} for k,v in self.r['qol']['assets'].items() if k.endswith('.zip')]}
    def check(self,prev=None,tag='a'*40):return validate(self.r,self.run,self.jobs,self.rel,tag,self.update,self.pr,prev)
    def test_candidate(self):self.assertEqual(self.check()['classification'],'reviewed-refresh-candidate');self.assertFalse(self.check()['productionWriteAllowed'])
    def test_duplicate(self):self.assertEqual(self.check(copy.deepcopy(self.r))['classification'],'unchanged')
    def test_wrong_run(self):
        self.run['head_sha']='d'*40
        with self.assertRaises(ValueError):self.check()
    def test_skipped_build(self):
        self.jobs[0]['steps']=[s for s in self.jobs[0]['steps'] if s['name']!='Build signed Android APK']
        with self.assertRaises(ValueError):self.check()
    def test_failed_publication(self):
        self.jobs[0]['steps']=[s for s in self.jobs[0]['steps'] if s['name']!='Publish new GitHub Release']
        with self.assertRaises(ValueError):self.check()
    def test_moved_tag(self):
        with self.assertRaises(ValueError):self.check(tag='d'*40)
    def test_wrong_apk_digest(self):
        self.rel['assets'][0]['digest']='sha256:'+'a'*64
        with self.assertRaises(ValueError):self.check()
    def test_metadata(self):
        self.update['versionCode']=151
        with self.assertRaises(ValueError):self.check()
    def test_missing_source_proof(self):
        self.pr['assets'][0]['sourceComparisons'].pop()
        with self.assertRaises(ValueError):self.check()
    def test_changed_qol_identity(self):
        self.pr['commit']='e'*40
        with self.assertRaises(ValueError):self.check()
    def test_stale_baseline(self):
        prev=copy.deepcopy(self.r);prev['android']['versionCode']=153
        with self.assertRaises(ValueError):self.check(prev)
    def test_same_code_conflict(self):
        prev=copy.deepcopy(self.r);prev['android']['apkDigest']='sha256:'+'a'*64
        with self.assertRaises(ValueError):self.check(prev)
    def test_runtime_claim(self):
        self.r['runtimeApproved']=True
        with self.assertRaises(ValueError):self.check()
if __name__=='__main__':unittest.main()
