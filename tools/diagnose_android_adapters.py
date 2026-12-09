#!/usr/bin/env python3
"""Review-only adapter diagnostics from the exact production Dart and published source.
No candidate execution, hash registration, native replacement approval or branch writes.
"""
import argparse, difflib, hashlib, json, re, subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
PLAN=json.loads((ROOT/'tools/adapter_diagnostic_plan.json').read_text())
PAIR=re.compile(r"\(r'''(.*?)''',\s*r'''(.*?)'''\)",re.S)
DIRECT=re.compile(r"source\.replaceFirst\(r'''(.*?)''',\s*r'''(.*?)'''\)",re.S)
HASH=re.compile(r"(?<![a-f0-9])[a-f0-9]{40}(?![a-f0-9])")
def git(root,*args):return subprocess.check_output(['git','-C',str(root),*args])
def head(root):return git(root,'rev-parse','HEAD').decode().strip()
def clean(root):return not git(root,'status','--porcelain','--untracked-files=no').strip()
def blob(text):
    b=text.replace('\r\n','\n').encode()
    return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def section(dart,selector):
    mark=f"if (file.endsWith('{selector}')) {{"
    start=dart.index(mark)
    nxt=re.search(r"\n    if \(file\.endsWith\(",dart[start+len(mark):])
    return dart[start:start+len(mark)+nxt.start()] if nxt else dart[start:]
def pairs_for(dart,feature):
    part=section(dart,feature['selector'])
    list_match=re.search(r'const replacements = <\(String, String\)>\[(.*?)\n        \];',part,re.S)
    # Tuple syntax also appears inside replaceFirst; only parse actual list entries.
    # Delimiter-bounded raw strings cannot consume a subsequent call.
    literal=r"((?:(?!''').)*)"
    pair=re.compile(r"\(r'''"+literal+r"''',\s*r'''"+literal+r"'''\)",re.S)
    direct=re.compile(r"source\.replaceFirst\(r'''"+literal+r"''',\s*r'''"+literal+r"'''\)",re.S)
    if not list_match and 'const replacements = <(String, String)>[' in part:
        list_match=re.search(r'const replacements = <\(String, String\)>\[(.*?)\n      \];',part,re.S)
    pairs=(pair.findall(list_match[1]) if list_match else [])+direct.findall(part)
    if feature['id']=='opened-and-account-lifecycle':
        m=re.search(r"const oldAccount = r'''(.*?)''';",part,re.S)
        n=re.search(r"source\.replaceFirst\(oldAccount, r'''(.*?)'''\)",part,re.S)
        if not m or not n:raise ValueError('Account revision anchor missing')
        pairs.append((m[1],n[1]))
    if len(pairs)!=feature['expectedPairs']:raise ValueError(f"Unexpected reviewed Dart pairs: {feature['id']} ({len(pairs)})")
    return pairs,sorted(set(HASH.findall(part)))
def anchor_status(old,new,source):
    # Replacement may contain its own old substring; distinguish pre-existing transformed text.
    before=source.count(old);after=source.count(new)
    if after:
        if before==0 or (old in new and before==after):return 'replacement-already-present'
        return 'ambiguous'
    if before==1 and after==0:return 'unique'
    if before==0:return 'missing'
    return 'ambiguous'
def inspect_pairs(old,new,pairs):
    ans=[]
    for a,b in pairs:
        ans.append({'anchorSha256':hashlib.sha256(a.encode()).hexdigest(),'anchorPreview':a.splitlines()[0][:150],
                    'baselineCount':old.count(a),'candidateCount':new.count(a),'status':anchor_status(a,b,new)})
    return ans
def apply_exact(source,pairs):
    if any(anchor_status(a,b,source)!='unique' for a,b in pairs):raise ValueError('Incomplete/ambiguous replacement group')
    for a,b in pairs:
        if source.count(a)!=1:raise ValueError('Overlapping replacement group')
        source=source.replace(a,b,1)
    return source
def compare_functions(old,new,pairs):
    result=subprocess.run(['node',str(ROOT/'tools/inspect_adapter_functions.js')],input=json.dumps({'baseline':old,'candidate':new,'anchors':[a for a,b in pairs]}),text=True,capture_output=True,check=True)
    return json.loads(result.stdout)
def read(root,path):
    p=root/path
    if not p.is_file() or p.is_symlink():return None
    return p.read_text(encoding='utf-8')
def dependency_changes(b,c,paths):
    return [p for p in paths if read(b,p)!=read(c,p)]
def report_feature(android,baseline,candidate,f,output):
    path=f['path'];old,new=read(baseline,path),read(candidate,path)
    row={'id':f['id'],'path':path,'kind':f['kind'],'risk':f['risk'],'runtimeApproved':False,
         'dependencyChanges':dependency_changes(baseline,candidate,f['dependencies']),
         'dependencyCoverage':'sampled explicit dependencies, not complete transitive closure'}
    if old is None or new is None:return dict(row,status='missing-source-review')
    row.update(baselineBlob=blob(old),candidateBlob=blob(new),changed=old!=new)
    dart=(android/'android_app/lib/services/js_bundle_service.dart').read_text()
    updater=(android/'android_app/lib/services/qol_update_service.dart').read_text()
    if f['kind']=='anchors':
        pairs,hashes=pairs_for(dart,f);row['registeredFingerprints']=hashes
        row['baselineFingerprintRegistered']=blob(old) in hashes if hashes else None
        row['candidateFingerprintRegistered']=blob(new) in hashes if hashes else None
        row['anchors']=inspect_pairs(old,new,pairs)
        functions=compare_functions(old,new,pairs);row['parser']=functions
        for i,entry in enumerate(row['anchors']):
            if functions['baseline']['parsed'] and functions['candidate']['parsed']:
                a=functions['baseline']['anchors'][i]['contexts'];b=functions['candidate']['anchors'][i]['contexts']
                entry['enclosingFunctionUnchanged']=len(a)==len(b)==1 and a[0] is not None and b[0] is not None and a[0]['sha256']==b[0]['sha256'] and a[0]['name']!='(anonymous)'
            else:entry['enclosingFunctionUnchanged']=False
        if not all(x['baselineCount']==1 for x in row['anchors']) or (hashes and blob(old) not in hashes):
            return dict(row,status='baseline-adapter-not-proven')
        if any(x['status']!='unique' for x in row['anchors']):
            return dict(row,status='anchor-changed-or-missing-manual-review')
        if not functions['baseline']['parsed'] or not functions['candidate']['parsed']:
            return dict(row,status='parser-unavailable-manual-review')
        adapted=apply_exact(new,pairs)
        file=output/'adapted'/path
        file.parent.mkdir(parents=True,exist_ok=True);file.write_text(adapted)
        checked=subprocess.run(['node','--check',str(file)],capture_output=True,text=True)
        row['syntaxPassed']=checked.returncode==0
        if not row['syntaxPassed']:
            file.unlink();return dict(row,status='transformed-syntax-failure')
        diff=''.join(difflib.unified_diff(new.splitlines(True),adapted.splitlines(True),'a/'+path,'b/'+path))
        d=output/'review-diffs'/(f['id']+'.diff');d.parent.mkdir(parents=True,exist_ok=True);d.write_text(diff)
        row['reviewDiff']=str(d.relative_to(output))
        # Even all exact matches and syntax success do not certify changed semantics.
        row['fingerprintProposal']=blob(new) if hashes and old!=new else None
        return dict(row,status='review-only-anchor-candidate' if old!=new else 'unchanged-source-adapter-replay')
    if f['kind']=='whole':
        native=read(android,f['native'])
        if native is None:return dict(row,status='missing-native-adapter-review')
        row['nativeAdapter']=f['native'];row['nativeAdapterBlob']=blob(native)
        if path=='content/chat-export.js':
            part=dart[dart.index("if (relative == 'content/chat-export.js'"):dart.index('return _androidDesktopOnlySource(relative, source);')]
            hashes=HASH.findall(part)
        else:
            line=next((x for x in dart.splitlines() if x.strip().startswith("'"+path+"':")), '')
            hashes=HASH.findall(line)
        row['registeredFingerprints']=sorted(set(hashes));row['baselineFingerprintRegistered']=blob(old) in hashes;row['candidateFingerprintRegistered']=blob(new) in hashes
        if old!=new:
            d=output/'upstream-diffs'/(f['id']+'.diff');d.parent.mkdir(parents=True,exist_ok=True)
            d.write_text(''.join(difflib.unified_diff(old.splitlines(True),new.splitlines(True),'a/'+path,'b/'+path)))
            row['upstreamDiff']=str(d.relative_to(output))
        return dict(row,status='whole-native-substitution-manual-merge' if old!=new else 'unchanged-whole-adapter-dependency-review')
    if f['kind']=='optional':
        line=next((x for x in updater.splitlines() if x.strip().startswith("'"+path+"':")), '')
        hashes=HASH.findall(line);row['registeredFingerprints']=hashes;row['candidateFingerprintRegistered']=blob(new) in hashes
        return dict(row,status='optional-fingerprint-review' if blob(new) not in hashes else 'unchanged-optional-fingerprint')
    anchors=["    const promise = import(chrome.runtime.getURL(path)).then(() => {","  function ensure(name) {","    return list;"]
    row['loaderAnchors']=[{'anchor':a,'baselineCount':old.count(a),'candidateCount':new.count(a)} for a in anchors]
    return dict(row,status='loader-anchor-review' if old!=new or any(new.count(a)!=1 for a in anchors) else 'unchanged-loader-dependency-review')
def main():
    p=argparse.ArgumentParser()
    for name in ('android','baseline','candidate','output'):p.add_argument('--'+name,type=Path,required=True)
    p.add_argument('--candidate-sha',required=True)
    a=p.parse_args()
    if head(a.android)!=PLAN['android'] or head(a.baseline)!=PLAN['reviewedQoL'] or head(a.candidate)!=a.candidate_sha or not all(clean(x) for x in (a.android,a.baseline,a.candidate)):raise ValueError('Exact clean source checkouts required')
    a.output.mkdir(parents=True,exist_ok=True)
    rows=[report_feature(a.android,a.baseline,a.candidate,f,a.output) for f in PLAN['features']]
    changed=git(a.baseline,'diff','--name-only',PLAN['reviewedQoL'],a.candidate_sha).decode().splitlines() if subprocess.run(['git','-C',str(a.baseline),'cat-file','-e',a.candidate_sha],capture_output=True).returncode==0 else None
    # Complete tracked-tree comparison, even with shallow separate checkouts.
    def tree(root):return {r.split(b'\t',1)[1].decode():r.split(b'\t',1)[0].decode() for r in git(root,'ls-tree','-rz','HEAD').split(b'\0') if r}
    bt,ct=tree(a.baseline),tree(a.candidate);changed=sorted(k for k in bt.keys()|ct.keys() if bt.get(k)!=ct.get(k))
    summary={'schema':'android-adapter-diagnostics/v1','android':head(a.android),'reviewedQoL':head(a.baseline),'candidate':head(a.candidate),'runtimeApproved':False,'publicationAllowed':False,'changedFiles':changed,'featureCount':len(rows),'rows':rows,'limitations':['Exact anchor and function-source evidence, not semantic proof','No active fingerprint or registry modifications','Whole native substitutions require manual merge','Dependency coverage is incomplete','No physical-device certification']}
    (a.output/'report.json').write_text(json.dumps(summary,indent=2)+'\n')
    lines=['# Android adapter diagnostic review','',f"Candidate: {summary['candidate']}",f"Tracked changed paths: {len(changed)}",'','| Feature | Status | Changed dependencies | Unique anchors |','|---|---|---:|---:|']
    for r in rows:
        lines.append(f"| {r['id']} | {r['status']} | {len(r['dependencyChanges'])} | {sum(x['status']=='unique' for x in r.get('anchors',[]))}/{len(r.get('anchors',[]))} |")
    lines+=['','Review-only. No runtime or publication approval.']
    (a.output/'report.md').write_text('\n'.join(lines)+'\n');print('\n'.join(lines))
if __name__=='__main__':main()
