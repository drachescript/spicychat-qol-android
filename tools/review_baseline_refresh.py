#!/usr/bin/env python3
"""Prototype reviewed baseline refresh. Strict read-only evidence; no active policy updates.
A moved desktop release tag is not the source identity of an already-published APK.
A new APK needs a release-produced exact source/asset receipt, not guessed current tags.
"""
import argparse,hashlib,json,re,subprocess,zipfile,io
from pathlib import Path
from verify_qol_release import get,digest
ROOT=Path(__file__).resolve().parents[1]
ANDROID='drachescript/spicychat-qol-android'
QOL='drachescript/spicychat-qol-extension'
API='https://api.github.com/repos/'
STEPS={'Require successful validation for release commit','Check out published stable SpicyChat QoL extension','Validate bundled stable QoL source','Build signed Android APK','Verify release files','Verify signed APK and release metadata integrity','Verify release source is still current'}
PUBLISH={'Publish new GitHub Release','Rotate same-version APK and publish hotfix'}
def sha(s):return isinstance(s,str) and re.fullmatch('[a-f0-9]{40}',s) is not None
def hash64(s):return isinstance(s,str) and re.fullmatch('sha256:[a-f0-9]{64}',s) is not None
def meta(repo,path):return json.loads(get(API+repo+'/'+path))
def fail_if(condition,message):
    if condition:raise ValueError(message)
def validate(receipt,run,jobs,release,tag_sha,update,package_report,previous=None):
    r=receipt; a=r['android']; q=r['qol']
    fail_if(r['schema']!='android-reviewed-baseline-receipt/v1','Unknown receipt schema')
    fail_if(not sha(a['commit']) or not sha(q['commit']) or not hash64(a['apkDigest']),'Malformed source or digest')
    fail_if(not re.fullmatch(r'v\d+\.\d+\.\d+',a['tag']) or not re.fullmatch(r'v\d+\.\d+\.\d+',q['tag']),'Malformed stable tags')
    fail_if(r.get('runtimeApproved') is not False or r.get('deviceCertified') is not False,'Unexpected runtime/device claim')
    fail_if(run['id']!=a['runId'] or run['head_sha']!=a['commit'] or run['name']!='Android Stable Release' or run['head_branch']!='main' or run['conclusion']!='success' or run['status']!='completed','Wrong or unsuccessful release workflow')
    fail_if(run.get('repository',{}).get('full_name')!=ANDROID or run.get('head_repository',{}).get('full_name')!=ANDROID,'Untrusted workflow repository')
    fail_if(run.get('path','').split('@')[0]!='.github/workflows/android-release.yml','Untrusted release workflow path')
    fail_if(run.get('event') not in ('workflow_run','workflow_dispatch'),'Untrusted release event')
    candidates=[j for j in jobs if j.get('name')=='release' and j.get('conclusion')=='success']
    fail_if(len(candidates)!=1,'Missing successful release job')
    passed={s['name'] for s in candidates[0]['steps'] if s['conclusion']=='success'}
    fail_if(not STEPS<=passed or len(PUBLISH&passed)!=1,'Release build, validation, integrity or publication skipped')
    fail_if(release['id']!=a['releaseId'] or release['tag_name']!=a['tag'] or release['draft'] or release['prerelease'],'APK release identity mismatch')
    # Existing hotfix tags may stay at an earlier commit. Never infer their source.
    fail_if(tag_sha!=a['commit'],'APK tag does not attest release source; explicit hotfix attestation required')
    assets={x['name']:x for x in release['assets']}
    apk='SpicyChat-QOL-Android-'+a['tag']+'.apk'
    fail_if(assets.get(apk,{}).get('digest')!=a['apkDigest'],'APK asset digest mismatch')
    fail_if(update['tag']!=a['tag'] or update['sha256']!=a['apkDigest'][7:] or update['versionCode']!=a['versionCode'] or update['versionName']!=a['tag'][1:],'APK metadata mismatch')
    fail_if(type(a['versionCode']) is not int or a['versionCode']<1,'Invalid APK versionCode')
    expected={'SHA256SUMS.txt','spicychat-qol-'+q['tag']+'-chrome.zip','spicychat-qol-'+q['tag']+'-firefox.zip'}
    fail_if(set(q['assets'])!=expected or any(not hash64(v) for v in q['assets'].values()),'Invalid QoL package identity')
    fail_if(package_report['tag']!=q['tag'] or package_report['commit']!=q['commit'] or package_report['releaseId']!=q['releaseId'],'QoL historical provenance mismatch')
    ziprows=package_report['assets']
    paths={'content/core.js','content/main.js','content/chat-export.js','content/on-demand-modules.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js'}
    fail_if(len(ziprows)!=2 or {x['asset']:'sha256:'+x['sha256'] for x in ziprows}!={k:v for k,v in q['assets'].items() if k.endswith('.zip')},'QoL archive digest mismatch')
    for x in ziprows:
        fail_if(len(x['sourceComparisons'])!=len(paths) or {y['path'] for y in x['sourceComparisons']}!=paths or any(y['identical'] is not True for y in x['sourceComparisons']),'Incomplete selected source comparison')
    if previous:
        fail_if(a['versionCode']<previous['android']['versionCode'],'Older APK cannot refresh reviewed baseline')
        fail_if(a['versionCode']==previous['android']['versionCode'] and r!=previous,'Conflicting same versionCode')
    return {'classification':'unchanged' if previous==r else 'reviewed-refresh-candidate','runtimeApproved':False,'deviceCertified':False,'productionWriteAllowed':False}
def asset(release,name,limit):
    a=next(x for x in release['assets'] if x['name']==name)
    url='https://github.com/'+ANDROID+'/releases/download/'+release['tag_name']+'/'+name
    fail_if(a['browser_download_url']!=url or a['size']>limit,'Unexpected asset URL or size')
    data=get(url,limit=limit)
    fail_if(len(data)!=a['size'] or a['digest']!='sha256:'+digest(data),'Asset bytes mismatch')
    return data
def main():
    p=argparse.ArgumentParser()
    p.add_argument('--evidence',type=Path,required=True);p.add_argument('--qol',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
    historical=a.evidence/'compatibility-evidence/c4f10ef35f817fd20e9955c285a24a702ddeb16e3eba66918be41dbb0046e078'
    previous=json.loads((historical/'receipt.json').read_text());provenance=json.loads((historical/'provenance.json').read_text())
    old=json.loads((ROOT/'tools/android_reviewed_release.json').read_text()); e=previous['event']
    fail_if(previous['decision']['classification']!='A' or previous['reviewedApkDigest']!=old['apkDigest'] or e['commit']!=old['qolCommit'] or e['assets']!=old['assets'],'Historical reviewed evidence mismatch')
    run=meta(ANDROID,'actions/runs/'+str(old['releaseRun']))
    jobs=meta(ANDROID,'actions/runs/'+str(old['releaseRun'])+'/jobs')['jobs']
    release=meta(ANDROID,'releases/latest')
    fail_if(release['tag_name']!=old['apkTag'],'New APK requires its own release-produced exact receipt; do not infer')
    tag_sha=meta(ANDROID,'commits/'+old['apkTag'])['sha']
    update=json.loads(asset(release,'update.json',200_000))
    receipt={'schema':'android-reviewed-baseline-receipt/v1','android':{'tag':old['apkTag'],'commit':old['androidCommit'],'apkDigest':old['apkDigest'],'runId':old['releaseRun'],'releaseId':release['id'],'versionCode':update['versionCode']},'qol':{'tag':e['tag'],'commit':e['commit'],'releaseId':e['releaseId'],'assets':e['assets']},'runtimeApproved':False,'deviceCertified':False}
    result=validate(receipt,run,jobs,release,tag_sha,update,provenance,receipt)
    # Verify the existing released APK bytes, not only API metadata.
    name='SpicyChat-QOL-Android-'+old['apkTag']+'.apk'
    apk=asset(release,name,100_000_000)
    sums=asset(release,'SHA256SUMS.txt',200_000).decode()
    fail_if(not any(line.split()==[old['apkDigest'][7:],name] for line in sums.splitlines()),'APK checksum manifest mismatch')
    fail_if(subprocess.check_output(['git','-C',str(a.qol),'rev-parse','HEAD'],text=True).strip()!=e['commit'],'Wrong historical QoL checkout')
    comparisons=[]
    with zipfile.ZipFile(io.BytesIO(apk)) as z:
        fail_if(len(z.namelist())!=len(set(z.namelist())),'Duplicate APK entry')
        for path in ('content/core.js','content/main.js','content/generation-metadata-loader.js','content/personas.js','content/chat-export.js'):
            target='assets/flutter_assets/assets/js/'+Path(path).name
            if target not in z.namelist():
                comparisons.append({'path':path,'status':'not-present-under-expected-path'});continue
            data=z.read(target);source=(a.qol/path).read_bytes()
            comparisons.append({'path':path,'status':'identical' if data==source else 'different','apkSha256':digest(data),'sourceSha256':digest(source)})
    fail_if(any(x['status']!='identical' for x in comparisons if x['path'] in ('content/core.js','content/main.js')),'APK core source mismatch')
    # Recheck current APK identity after download; desktop tag may have moved.
    fail_if(meta(ANDROID,'releases/latest')['id']!=release['id'] or next(x for x in meta(ANDROID,'releases/latest')['assets'] if x['name']==name)['digest']!=old['apkDigest'],'APK release changed during audit')
    live_qol=meta(QOL,'commits/'+e['tag'])['sha']
    result.update(receipt=receipt,embeddedSourceComparisons=comparisons,liveHistoricalTagCommit=live_qol,historicalTagMoved=live_qol!=e['commit'],apkBytesVerified=len(apk),historicalReceiptCommit='a47bb58422028c0dcc30ea4190ccd55e9ee45558',limitations=['Historical baseline reconstructed using independently persisted pre-rebuild evidence','New release must emit exact source and package receipt in trusted release workflow','Hotfix source attestation requires explicit new contract','No baseline or runtime changes performed'])
    a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,indent=2))
if __name__=='__main__':main()
