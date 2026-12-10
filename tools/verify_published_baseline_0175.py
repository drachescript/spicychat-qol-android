#!/usr/bin/env python3
"""Reconstruct a review-only baseline from real sealed validation + published APK."""
import argparse,json,io,zipfile,subprocess,hashlib
from pathlib import Path
import review_baseline_refresh as R
from rehearse_review_handoff import emit,accept
from verify_release_event import validate as event_validate
from diagnose_android_adapters import head,clean
from verify_qol_release import get,digest
ORACLE='5287ae2b02b4f45be5636e2ebb7cafb972d6edc7'
QOL='4b81eb7b4345a38b9a5a89a274743e412b35273d'
RUN=48432378757;VALIDATION=48432124645;ARTIFACT=16346708659
APK_HASH='sha256:ee4627456ed397b724efd2b0371d7bf9399c76379ae45ad0344ce69f828c20ef'
# New successful release pipeline explicitly consumes sealed validation identity.
NEW_STEPS={'Require successful validation for release commit','Download corresponding successful validation handoff','Verify exact published QoL validation identity','Check out validated published stable SpicyChat QoL extension','Build signed Android APK','Verify release files','Verify signed APK and release metadata integrity','Verify release source is still current','Recheck validated QoL identity immediately before publication'}
def require(x,msg):
    if not x:raise ValueError(msg)
def validate_handoff(e,run,jobs,artifact,source,manifest_sha,tree):
    require(e['schema']=='android-validation-handoff/v1' and e['androidCommit']==source and e['validationRun']==run['id'] and e['validationAttempt']==run['run_attempt'],'Handoff source/run/attempt mismatch')
    require(run['name']=='Android Validate' and run['head_sha']==source and run['head_branch']=='main' and run['status']=='completed' and run['conclusion']=='success' and run['event']=='push','Unsuccessful or wrong validation')
    require(run['repository']['full_name']==R.ANDROID and run['head_repository']['full_name']==R.ANDROID and run['path'].split('@')[0]=='.github/workflows/android-validate.yml','Wrong validation workflow')
    require(len(jobs)==1 and jobs[0]['name']=='validate' and jobs[0]['conclusion']=='success','Missing successful validation job')
    passed={x['name'] for x in jobs[0]['steps'] if x['conclusion']=='success'}
    require({'Flutter regression tests','Verify immutable QoL evidence and seal successful validation','Upload exact validation handoff'}<=passed,'Validation not sealed')
    require(artifact['id']==ARTIFACT and artifact['name']=='android-validation-handoff-'+str(run['run_attempt']) and not artifact['expired'],'Unexpected validation artifact')
    require(e['sourceFingerprint']=={'tree':tree,'manifestSha256':manifest_sha},'QoL tree or manifest mismatch')
    return e['event']
def main():
    p=argparse.ArgumentParser()
    for x in ('oracle','qol','handoff','provenance','output'):p.add_argument('--'+x,type=Path,required=True)
    a=p.parse_args()
    require(head(a.oracle)==ORACLE and head(a.qol)==QOL and clean(a.oracle) and clean(a.qol),'Wrong or modified checkout')
    e=json.loads(a.handoff.read_text());provenance=json.loads(a.provenance.read_text())
    v=R.meta(R.ANDROID,'actions/runs/'+str(VALIDATION));vj=R.meta(R.ANDROID,'actions/runs/'+str(VALIDATION)+'/jobs')['jobs']
    arts=R.meta(R.ANDROID,'actions/runs/'+str(VALIDATION)+'/artifacts')['artifacts']
    artifact=next(x for x in arts if x['id']==ARTIFACT)
    event=validate_handoff(e,v,vj,artifact,ORACLE,digest((a.qol/'manifest.json').read_bytes()),subprocess.check_output(['git','-C',str(a.qol),'rev-parse','HEAD^{tree}'],text=True).strip())
    require(event['commit']==QOL,'Unexpected exact QoL source')
    qrel=R.meta(R.QOL,'releases/tags/'+event['tag']);event_validate(event,qrel,R.meta(R.QOL,'commits/'+event['tag'])['sha'])
    run=R.meta(R.ANDROID,'actions/runs/'+str(RUN));jobs=R.meta(R.ANDROID,'actions/runs/'+str(RUN)+'/jobs')['jobs']
    rel=R.meta(R.ANDROID,'releases/latest');require(rel['tag_name']=='v0.1.75','Unexpected current APK')
    tag=R.meta(R.ANDROID,'commits/'+rel['tag_name'])['sha']
    update=json.loads(R.asset(rel,'update.json',200000))
    receipt={'schema':'android-reviewed-baseline-receipt/v1','android':{'tag':rel['tag_name'],'commit':ORACLE,'apkDigest':APK_HASH,'runId':RUN,'releaseId':rel['id'],'versionCode':153},'qol':{'tag':event['tag'],'commit':event['commit'],'releaseId':event['releaseId'],'assets':event['assets']},'runtimeApproved':False,'deviceCertified':False}
    # Reuse validator with exact updated release-stage contract; old tests stay intact.
    R.STEPS=NEW_STEPS
    envelope=emit(receipt,run,jobs,rel,tag,update,provenance)
    decision=accept(envelope,run,jobs,rel,tag,update,provenance,receipt)
    require(decision['classification']=='unchanged','Duplicate receipt not idempotent')
    name='SpicyChat-QOL-Android-v0.1.75.apk';apk=R.asset(rel,name,100_000_000)
    sums=R.asset(rel,'SHA256SUMS.txt',200000).decode()
    require(any(x.split()==[APK_HASH[7:],name] for x in sums.splitlines()),'APK checksum mismatch')
    prefix='assets/flutter_assets/assets/'
    paths={'content/core.js':'js/core.js','content/main.js':'js/main.js','content/generation-metadata-loader.js':'js/generation-metadata-loader.js','content/personas.js':'js/personas.js','content/persona-reader.js':'js/persona-reader.js','content/chat-export.js':'js/chat-export.js','content/on-demand-modules.js':'js/on-demand-modules.js','settings/options-section-navigation.js':'options/options-section-navigation.js'}
    checks=[]
    with zipfile.ZipFile(io.BytesIO(apk)) as z:
        require(len(z.namelist())==len(set(z.namelist())),'Duplicate APK entries')
        for src,dest in paths.items():
            require(z.read(prefix+dest)==(a.qol/src).read_bytes(),'Embedded source mismatch: '+src)
            checks.append(src)
        for name2 in ('chat-export-recovery.js','options-nav-current.js'):
            require(z.read(prefix+'native/'+name2)==(a.oracle/'android_app/assets/native'/name2).read_bytes(),'Native adapter mismatch: '+name2)
            checks.append('native/'+name2)
    final=R.meta(R.ANDROID,'releases/latest')
    require(final['id']==rel['id'] and next(x for x in final['assets'] if x['name']==name)['digest']==APK_HASH and R.meta(R.ANDROID,'commits/'+rel['tag_name'])['sha']==ORACLE,'APK changed during audit')
    event_validate(event,R.meta(R.QOL,'releases/tags/'+event['tag']),R.meta(R.QOL,'commits/'+event['tag'])['sha'])
    candidate={'schema':'android-reviewed-release/v1','androidCommit':ORACLE,'apkTag':rel['tag_name'],'apkDigest':APK_HASH,'releaseRun':RUN,'qolTag':event['tag'],'qolCommit':QOL,'assets':event['assets'],'bridge':1,'deviceCertified':False}
    a.output.mkdir(parents=True,exist_ok=True)
    (a.output/'proposed-reviewed-release.json').write_text(json.dumps(candidate,indent=2)+'\n')
    result={'candidate':candidate,'validationRun':VALIDATION,'validationArtifact':ARTIFACT,'artifactDigest':artifact['digest'],'apkBytesVerified':len(apk),'embeddedComparisons':checks,'duplicateDecision':decision,'envelope':envelope,'runtimeApproved':False,'productionWriteAllowed':False}
    (a.output/'refresh-evidence.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,indent=2))
if __name__=='__main__':main()
