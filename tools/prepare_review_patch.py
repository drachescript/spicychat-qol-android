#!/usr/bin/env python3
"""Generate review-only diffs. No worktree mutation, merge, approval or release."""
import argparse,difflib,json,re,subprocess
from pathlib import Path

FILES={
 'android_app/lib/screens/adaptive_webview_host.dart':2,
 'android_app/lib/screens/options_screen.dart':1,
 'android_app/lib/screens/webview_screen.dart':6,
 'android_app/lib/services/android_private_storage.dart':1,
 'android_app/lib/services/js_bundle_service.dart':3,
 'android_app/lib/services/qol_update_service.dart':2,
}
VERSION_SET=re.compile(r"\{(?:'0\.3\.\d+', )*'0\.3\.18'\}")
def extend(text,expected):
    text,n=VERSION_SET.subn(lambda m:m[0][:-1]+", '0.3.19'}",text)
    if n!=expected: raise ValueError(f'Expected {expected} known gates, got {n}')
    return text

def prepare(root, candidate):
    output={}
    for path,count in FILES.items():
        original=(root/path).read_text()
        updated=extend(original,count)
        if path.endswith('android_private_storage.dart'):
            old='requires reviewed QoL 0.3.3 through 0.3.18'
            if updated.count(old)!=1: raise ValueError('Ambiguous diagnostic')
            updated=updated.replace(old,old[:-2]+'19')
        if path.endswith('js_bundle_service.dart'):
            old="_extensionVersion == '0.3.18' ?"
            if updated.count(old)!=1: raise ValueError('Ambiguous Settings selector')
            updated=updated.replace(old,"const {'0.3.18', '0.3.19'}.contains(_extensionVersion) ?")
        output[path]=updated
    return output

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--baseline',type=Path,required=True)
    p.add_argument('--oracle',type=Path,required=True)
    p.add_argument('--candidate',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    a=p.parse_args()
    assert json.loads((a.candidate/'manifest.json').read_text())['version']=='0.3.19'
    out=prepare(a.baseline,a.candidate)
    diffs=[]; residual=[]
    for path,new in out.items():
        old=(a.baseline/path).read_text()
        actual=(a.oracle/path).read_text()
        diffs.extend(difflib.unified_diff(old.splitlines(True),new.splitlines(True),'a/'+path,'b/'+path))
        if new!=actual:
            residual.append({'path':path,'diff':''.join(difflib.unified_diff(new.splitlines(True),actual.splitlines(True),'generated/'+path,'manual/'+path))})
    # Also report native changes outside the narrow generator scope; never assume absent.
    changed=subprocess.check_output(['git','-C',str(a.oracle),'diff','--name-only','b53e57346682f40e21eea14501fc962721068bdd','HEAD'],text=True).splitlines()
    other=[x for x in changed if x not in FILES and not x.startswith(('extension/','android_app/assets/'))]
    a.output.mkdir(parents=True,exist_ok=True)
    (a.output/'review-only.diff').write_text(''.join(diffs))
    report={'classification':'D','approved':False,'generatedFiles':list(out),'exactOracleMatches':len(out)-len(residual),'residual':residual,'otherManualChanges':other,'reason':'Version-gate diff is not sufficient; native dependency and behavior review required'}
    (a.output/'patch-evidence.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report,indent=2))
    assert residual, 'Historical oracle must expose missed non-routine changes'
    assert any('strict:true' in row['diff'] for row in residual), 'Must detect missing strict read'
if __name__=='__main__':main()
