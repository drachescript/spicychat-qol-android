import copy,json,unittest
from test_review_baseline_refresh import RefreshTests
from rehearse_review_handoff import handoff,receive,route,emit,accept,schedule_model
class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.tag='v0.3.20';self.sha='a'*40
        self.assets={'SHA256SUMS.txt':'sha256:'+'b'*64,'spicychat-qol-v0.3.20-chrome.zip':'sha256:'+'c'*64,'spicychat-qol-v0.3.20-firefox.zip':'sha256:'+'d'*64}
        self.event={'schema':'qol-stable-release/v1','repository':'drachescript/spicychat-qol-extension','tag':self.tag,'commit':self.sha,'releaseId':12,'assets':self.assets}
        self.rel={'id':12,'tag_name':self.tag,'draft':False,'prerelease':False,'assets':[{'name':k,'digest':v} for k,v in self.assets.items()]}
    def test_exact_and_duplicate(self):
        h=handoff(self.event,self.rel,self.sha)
        self.assertEqual(receive(h,self.rel,self.sha,set())['status'],'review-needed')
        self.assertEqual(receive(h,self.rel,self.sha,{h['key']})['status'],'duplicate')
    def test_moved_tag(self):
        h=handoff(self.event,self.rel,self.sha)
        with self.assertRaises(ValueError):receive(h,self.rel,'b'*40,set())
    def test_rebuilt_assets(self):
        h=handoff(self.event,self.rel,self.sha);self.rel['assets'][0]['digest']='sha256:'+'e'*64
        with self.assertRaises(ValueError):receive(h,self.rel,self.sha,set())
    def test_forged_key(self):
        h=handoff(self.event,self.rel,self.sha);h['key']='x'
        with self.assertRaises(ValueError):receive(h,self.rel,self.sha,set())
    def test_draft(self):
        self.rel['draft']=True
        with self.assertRaises(ValueError):handoff(self.event,self.rel,self.sha)
    def test_routing(self):
        self.assertFalse(route(publication_verified=False,credential_available=True)['dispatch'])
        self.assertFalse(route(publication_verified=True,credential_available=False)['dispatch'])
        self.assertTrue(route(publication_verified=True,credential_available=True)['requiresExplicitCredential'])
    def test_schedule_model(self):
        self.assertEqual(schedule_model()[0]['meanWaitHours'],12)
        self.assertEqual(schedule_model()[-1]['checksPerDay'],4)
class ReceiptTests(unittest.TestCase):
    def setUp(self):
        f=RefreshTests();f.setUp();f.run['run_attempt']=1;self.f=f
    def emit(self):
        f=self.f
        return emit(f.r,f.run,f.jobs,f.rel,'a'*40,f.update,f.pr)
    def accept(self,e,prev=None):
        f=self.f
        return accept(e,f.run,f.jobs,f.rel,'a'*40,f.update,f.pr,prev)
    def test_emission_and_consume(self):
        e=self.emit();self.assertEqual(self.accept(e)['classification'],'reviewed-refresh-candidate')
        self.assertEqual(self.accept(e,copy.deepcopy(self.f.r))['classification'],'unchanged')
    def test_attempt_mismatch(self):
        e=self.emit();self.f.run['run_attempt']=2
        with self.assertRaises(ValueError):self.accept(e)
    def test_digest_mismatch(self):
        e=self.emit();e['provenanceSha256']='a'*64
        with self.assertRaises(ValueError):self.accept(e)
    def test_no_runtime_claim(self):
        e=self.emit();e['decision']['runtimeApproved']=True
        with self.assertRaises(ValueError):self.accept(e)
    def test_stale_baseline(self):
        e=self.emit();prev=copy.deepcopy(self.f.r);prev['android']['versionCode']=153
        with self.assertRaises(ValueError):self.accept(e,prev)
if __name__=='__main__':unittest.main()
