#!/usr/bin/env python3
"""Stable QoL review evidence. Never modifies the runtime or publishes an APK."""
import argparse,difflib,hashlib,json,re,subprocess
from pathlib import Path
from verify_qol_release import get,digest
from verify_release_event import validate
from compatibility_decision import BASE,decide

ROOT=Path(__file__).resolve().parents[1]
API='https://api.github.com/repos/drachescript/spicychat-qol-extension'
ANDROID_API='https://api.github.com/repos/drachescript/spicychat-qol-android'
REGISTRY='android_app/lib/services/android_compatibility_registry.dart'
def git(repo,*args):
    return subprocess.check_output(['git','-C',str(repo),*args])
def tree(repo):
    out={}
    for row in git(repo,'ls-tree','-rz','HEAD').split(b'\0'):
        if row:
            meta,name=row.split(b'\t',1);out[name.decode()]=meta.decode()
    return out
def manifest_issues(m):
    if not isinstance(m,dict):return ['Malformed manifest']
    issues=[]
    c=m.get('androidCompatibility',{})
    if not isinstance(c,dict):return ['Malformed native compatibility declaration']
    if set(c)-{'minBridgeVersion','requiredNativeFeatures'}:issues.append('Unknown compatibility fields')
    minimum=c.get('minBridgeVersion',m.get('minAndroidBridgeVersion',1))
    if type(minimum) is not int or minimum<1:issues.append('Malformed bridge version')
    elif minimum>1:issues.append('Native bridge upgrade required')
    required=c.get('requiredNativeFeatures',[])
    if not isinstance(required,list):issues.append('Malformed native feature requirements')
    elif required:issues.append('Unapproved native feature requirements')
    groups=m.get('content_scripts',[])
    if not isinstance(groups,list):return issues+['Malformed content script declarations']
    for group in groups:
        if not isinstance(group,dict):issues.append('Malformed content script group')
        elif group.get('world')=='MAIN':
            paths=group.get('js',[])
            if not isinstance(paths,list) or any(p!='content/card-token-main.js' for p in paths):issues.append('Unreviewed MAIN-world script')
    return issues
def read_manifest(repo):
    return json.loads((repo/'manifest.json').read_text())
def release_event(tag=None,sha=None):
    if tag is not None and not re.fullmatch(r'v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)',tag):raise ValueError('Invalid stable tag')
    release=json.loads(get(API+('/releases/tags/'+tag if tag else '/releases/latest')))
    tag=release['tag_name']
    if not re.fullmatch(r'v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)',tag):raise ValueError('Invalid resolved tag')
    actual=json.loads(get(API+'/commits/'+tag))['sha']
    if sha is not None and actual!=sha:raise ValueError('Published source mismatch')
    event=dict(schema='qol-stable-release/v1',repository='drachescript/spicychat-qol-extension',tag=tag,commit=actual,releaseId=release['id'],assets={a['name']:a['digest'] for a in release['assets']})
    validate(event,release,actual)
    return event
def apk_baseline_current():
    r=json.loads(get(ANDROID_API+'/releases/latest'))
    assets={a['name']:a.get('digest') for a in r['assets']}
    return not r['draft'] and not r['prerelease'] and r['tag_name']==BASE['apkTag'] and assets.get('SpicyChat-QOL-Android-'+BASE['apkTag']+'.apk')==BASE['apkDigest'] and json.loads(get(ANDROID_API+'/commits/'+BASE['apkTag']))['sha']==BASE['androidCommit']
def candidate_patch(source,old,new):
    # Strictly review-only version registration, never extends the private runtime itself.
    if not re.fullmatch(r'0\.3\.(0|[1-9]\d*)',old) or not re.fullmatch(r'0\.3\.(0|[1-9]\d*)',new) or int(new.split('.')[-1])!=int(old.split('.')[-1])+1:
        return None
    anchor="'"+old+"'};"
    names=['privateStorage','multiWebView','retainedStorage','openedLifecycle','localFeatures','reportLinks','reportSettings','legacyChangelog','lazySettings','settingsNavigation','exportCurrent']
    out=source
    for name in names:
        pattern=r"(?m)^  static const "+name+r" = <String>\{(?:'0\.3\.\d+', )*"+re.escape(anchor)+r"$"
        out,n=re.subn(pattern,lambda m:m[0][:-2]+", '"+new+"'};",out)
        if n!=1:return None
    return ''.join(difflib.unified_diff(source.splitlines(True),out.splitlines(True),'a/'+REGISTRY,'b/'+REGISTRY))
def main():
    p=argparse.ArgumentParser()
    p.add_argument('--resolve',action='store_true');p.add_argument('--tag');p.add_argument('--sha')
    p.add_argument('--event',type=Path);p.add_argument('--baseline',type=Path);p.add_argument('--candidate',type=Path);p.add_argument('--output',type=Path,required=True)
    a=p.parse_args()
    if a.resolve:
        if bool(a.tag)!=bool(a.sha):raise ValueError('Exact tag and SHA required together')
        event=release_event(a.tag,a.sha)
        a.output.parent.mkdir(parents=True,exist_ok=True)
        a.output.write_text(json.dumps(event,sort_keys=True,indent=2)+'\n')
        return
    e=json.loads(a.event.read_text())
    if e!=release_event(e['tag'],e['commit']):raise ValueError('Release identity changed before verification')
    if git(a.baseline,'rev-parse','HEAD').decode().strip()!=BASE['qolCommit'] or git(a.candidate,'rev-parse','HEAD').decode().strip()!=e['commit']:
        raise ValueError('Wrong checkout')
    for repo in (a.baseline,a.candidate):
        if git(repo,'status','--porcelain','--untracked-files=no').strip():raise ValueError('Modified source checkout')
    a.output.mkdir(parents=True,exist_ok=True)
    provenance=a.output/'provenance.json'
    subprocess.run(['python3',str(ROOT/'tools/verify_qol_release.py'),e['tag'],e['commit'],str(a.candidate),str(provenance)],check=True)
    if e!=release_event(e['tag'],e['commit']):raise ValueError('Release changed during audit')
    checksum=get('https://github.com/drachescript/spicychat-qol-extension/releases/download/'+e['tag']+'/SHA256SUMS.txt')
    if 'sha256:'+digest(checksum)!=e['assets']['SHA256SUMS.txt']:raise ValueError('Checksum manifest changed')
    pr=json.loads(provenance.read_text())
    expected_paths={'content/core.js','content/main.js','content/chat-export.js','content/on-demand-modules.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js'}
    for row in pr['assets']:
        if len(row['sourceComparisons'])!=len(expected_paths) or {x['path'] for x in row['sourceComparisons']}!=expected_paths or not all(x['identical'] is True for x in row['sourceComparisons']):raise ValueError('Selected source verification incomplete')
    bm,cm=read_manifest(a.baseline),read_manifest(a.candidate)
    if cm['version']!=e['tag'][1:]:raise ValueError('Manifest version mismatch')
    bt,ct=tree(a.baseline),tree(a.candidate)
    changed=sorted(k for k in bt.keys()|ct.keys() if bt.get(k)!=ct.get(k))
    issues=manifest_issues(cm)
    decision=decide(e,pr,issues)
    current=apk_baseline_current()
    if not current:
        decision=dict(classification='D',apkRequired=None,runtimeApproved=False,publicationAllowed=False,reason='Published APK identity changed; refresh reviewed baseline after manual review')
    patch=None
    if current and not issues and decision['classification']=='D' and changed==['manifest.json'] and {k:v for k,v in bm.items() if k not in ('version','version_name')}=={k:v for k,v in cm.items() if k not in ('version','version_name')}:
        patch=candidate_patch((ROOT/REGISTRY).read_text(),bm['version'],cm['version'])
        if patch:
            decision=dict(classification='B',apkRequired=None,runtimeApproved=False,publicationAllowed=False,reason='Version-only source candidate; generated review diff requires actual build and manual approval')
    key=hashlib.sha256(json.dumps({'event':e,'reviewedApk':BASE['apkDigest'],'reviewedQoL':BASE['qolCommit'],'reviewSchema':'android-stable-review/v1','apkBaselineCurrent':current},sort_keys=True,separators=(',',':')).encode()).hexdigest()
    report={'schema':'android-stable-review/v1','eventKey':key,'event':e,'reviewedApk':BASE['apkTag'],'reviewedQoL':BASE['qolTag'],'reviewedApkDigest':BASE['apkDigest'],'apkBaselineCurrent':current,'decision':decision,'manifestIssues':issues,'changedFiles':changed,'patchPrepared':bool(patch),'deviceCertified':False,'fullPackageSourceAttestation':False}
    (a.output/'receipt.json').write_text(json.dumps(report,sort_keys=True,indent=2)+'\n')
    if patch:(a.output/'review-only.diff').write_text(patch)
    print(json.dumps({k:v for k,v in report.items() if k!='changedFiles'},indent=2))
if __name__=='__main__':main()
