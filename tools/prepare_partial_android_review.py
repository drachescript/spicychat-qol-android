#!/usr/bin/env python3
"""Review artifacts only. Never writes the Android checkout or registers a new version."""
import argparse,difflib,json,re,subprocess,tempfile
from pathlib import Path
from diagnose_android_adapters import PLAN,blob,head,clean,section,pairs_for,apply_exact
DART='android_app/lib/services/js_bundle_service.dart'
REGISTRY='android_app/lib/services/android_compatibility_registry.dart'
def diff(a,b,path):
    return ''.join(difflib.unified_diff(a.splitlines(True),b.splitlines(True),'a/'+path,'b/'+path))
def extend_fingerprint(dart,f,old,new):
    part=section(dart,f['selector'])
    if old==new or not re.fullmatch('[a-f0-9]{40}',new) or new in part:raise ValueError('Invalid candidate identity')
    if f['id']=='persona-history-settings':
        raise ValueError('Persona history legacy guard requires semantic review')
    if f['id']=='opened-and-account-lifecycle':
        marker="'"+old+"'}.contains(blob)"
        if part.count(marker)!=1:raise ValueError('Unexpected main set')
        nextpart=part.replace(marker,"'"+old+"','"+new+"'}.contains(blob)",1)
        marker="if (blob == '"+old+"') {"
        if nextpart.count(marker)!=1:raise ValueError('Missing exact account gate')
        nextpart=nextpart.replace(marker,"if (blob == '"+old+"' || blob == '"+new+"') {",1)
    else:
        marker="'"+old+"'}.contains(blob)"
        if part.count(marker)!=1:raise ValueError('Unexpected fingerprint set')
        nextpart=part.replace(marker,"'"+old+"', '"+new+"'}.contains(blob)",1)
    if dart.count(part)!=1:raise ValueError('Nonunique Dart section')
    return dart.replace(part,nextpart,1)
def merge_three(base,native,upstream):
    with tempfile.TemporaryDirectory() as tmp:
        paths=[Path(tmp)/s for s in ('native','base','upstream')]
        for path,s in zip(paths,(native,base,upstream)):path.write_text(s)
        r=subprocess.run(['git','merge-file','-p','--diff3','-L','ANDROID_NATIVE','-L','REVIEWED_UPSTREAM','-L','NEW_UPSTREAM',*[str(p) for p in paths]],capture_output=True,text=True)
        if r.returncode<0 or r.returncode>127 or (r.returncode and not re.search(r'^<<<<<<< ANDROID_NATIVE$',r.stdout,re.M)):
            raise ValueError('Merge tool failure: '+r.stderr[:200])
        return r.stdout,r.returncode
def syntax(path):
    r=subprocess.run(['node','--check',str(path)],capture_output=True,text=True)
    return r.returncode==0
def main():
    a=argparse.ArgumentParser()
    for x in ('android','baseline','candidate','diagnostics','output'):a.add_argument('--'+x,type=Path,required=True)
    args=a.parse_args()
    data=json.loads((args.diagnostics/'report.json').read_text())
    assert head(args.android)==PLAN['android'] and head(args.baseline)==PLAN['reviewedQoL'] and head(args.candidate)==data['candidate']
    assert all(clean(p) for p in (args.android,args.baseline,args.candidate))
    assert data['runtimeApproved'] is False
    out=args.output;out.mkdir(parents=True,exist_ok=True)
    dart=(args.android/DART).read_text();patched=dart
    fs={f['id']:f for f in PLAN['features']}
    rows=[];merges=[]
    for row in data['rows']:
        f=fs[row['id']]
        if row['id'] in ('shared-storage','opened-and-account-lifecycle','generation-metadata') and row['status']=='review-only-anchor-candidate' and row.get('syntaxPassed') and row.get('fingerprintProposal'):
            old=(args.baseline/f['path']).read_text();new=(args.candidate/f['path']).read_text()
            assert blob(old)==row['baselineBlob'] and blob(new)==row['candidateBlob']
            pairs,_=pairs_for(dart,f)
            assert apply_exact(new,pairs)==(args.diagnostics/'adapted'/f['path']).read_text()
            patched=extend_fingerprint(patched,f,blob(old),blob(new))
            rows.append({'id':f['id'],'old':blob(old),'proposed':blob(new),'status':'review-only-exact-fingerprint-addition'})
        if f['kind']=='whole':
            old=(args.baseline/f['path']).read_text();new=(args.candidate/f['path']).read_text()
            native=(args.android/f['native']).read_text()
            if old==new:
                merges.append({'id':f['id'],'status':'upstream-identical-dependencies-still-require-review'});continue
            assert row['baselineFingerprintRegistered'] is True
            merged,n=merge_three(old,native,new)
            dest=out/'native-merge'/(f['id']+('.conflict.txt' if n else '.js'));dest.parent.mkdir(parents=True,exist_ok=True);dest.write_text(merged)
            entry={'id':f['id'],'conflictCount':n,'status':'conflicts-manual-review' if n else 'clean-text-merge-review-only','syntaxPassed':False,'file':str(dest.relative_to(out))}
            if not n:entry['syntaxPassed']=syntax(dest)
            merges.append(entry)
    proposal=diff(dart,patched,DART)
    assert rows and proposal and '0.3.20' not in proposal
    (out/'review-only-fingerprints.diff').write_text(proposal)
    (out/'scratch-js-bundle-service.dart').write_text(patched)
    # Registry additions are intentionally NOT proposed as safe. Map each gate
    # to its actual uses so reviewers see the remaining dependency obligations.
    reg=(args.android/REGISTRY).read_text()
    gates=[]
    for name,versions in re.findall(r'static const (\w+) = <String>\{([^}]+)\};',reg):
        if "'0.3.19'" not in versions:continue
        uses=[]
        for path in sorted((args.android/'android_app/lib').rglob('*.dart')):
            if path.name=='android_compatibility_registry.dart':continue
            for i,line in enumerate(path.read_text().splitlines(),1):
                if 'AndroidCompatibilityRegistry.'+name in line:uses.append({'path':str(path.relative_to(args.android)),'line':i})
        gates.append({'gate':name,'uses':uses,'status':'withheld-pending-integrated-runtime-review'})
    report={'schema':'android-partial-review-candidate/v1','source':data['candidate'],'android':data['android'],'fingerprintProposals':rows,'nativeMerges':merges,'registryReview':gates,'runtimeApproved':False,'publicationAllowed':False}
    (out/'candidate.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
if __name__=='__main__':main()
