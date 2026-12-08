#!/usr/bin/env python3
"""Generalized historical replay only. Never writes runtime files or approves versions."""
import argparse,difflib,json,re,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
CASES=json.loads((ROOT/'tools/android_review_plans.json').read_text())
FILES=['screens/adaptive_webview_host.dart','screens/options_screen.dart','screens/webview_screen.dart','services/android_private_storage.dart','services/js_bundle_service.dart','services/qol_update_service.dart']
def git(repo,*args):return subprocess.check_output(['git','-C',str(repo),*args],text=True)
def prepare(text,old,new):
    if not all(re.fullmatch(r'0\.3\.(0|[1-9]\d*)',x) for x in (old,new)) or int(new.split('.')[-1])!=int(old.split('.')[-1])+1:raise ValueError('Invalid adjacent version')
    pattern=r"\{(?:'0\.3\.\d+', )*'"+re.escape(old)+r"'\}"
    return re.subn(pattern,lambda m:m[0][:-1]+", '"+new+"'}",text)
def main():
    p=argparse.ArgumentParser();p.add_argument('--repo',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
    a.output.mkdir(parents=True,exist_ok=True)
    reports=[]
    for old,new,base,oracle in CASES:
        for sha in (base,oracle):
            if git(a.repo,'rev-parse',sha+'^{commit}').strip()!=sha:raise ValueError('Unexpected source identity')
        patch=[]; exact=[]; residual=[]; generated=[]; edits=0
        for relative in FILES:
            path='android_app/lib/'+relative
            src=git(a.repo,'show',base+':'+path)
            out,n=prepare(src,old,new)
            if not n:continue
            edits+=n;generated.append(path)
            actual=git(a.repo,'show',oracle+':'+path)
            patch.extend(difflib.unified_diff(src.splitlines(True),out.splitlines(True),'a/'+path,'b/'+path))
            (exact if out==actual else residual).append(path)
        changed=git(a.repo,'diff','--name-only',base,oracle).splitlines()
        other=[x for x in changed if x.startswith('android_app/lib/') and x not in generated]
        report=dict(previous=old,candidate=new,baseline=base,oracle=oracle,gateEdits=edits,exact=exact,residual=residual,otherNativeChanges=other,classification='D',approved=False)
        reports.append(report);print(json.dumps(report))
        dest=a.output/('qol-'+new);dest.mkdir(exist_ok=True);(dest/'review-only.diff').write_text(''.join(patch));(dest/'report.json').write_text(json.dumps(report,indent=2)+'\n')
    (a.output/'historical-replay.json').write_text(json.dumps(reports,indent=2)+'\n')
    assert all(r['gateEdits']>0 for r in reports) and any(r['residual'] or r['otherNativeChanges'] for r in reports)
if __name__=='__main__':main()
