#!/usr/bin/env python3
"""Conservative decision and durable, immutable review receipt; no runtime admission."""
import argparse,json,hashlib,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
BASE=json.loads((ROOT/'tools/android_reviewed_release.json').read_text())
def decide(event,provenance,manifest_issues=(),baseline=BASE):
    result={'classification':'D','apkRequired':None,'publicationAllowed':False,'runtimeApproved':False}
    if event.get('commit')!=provenance.get('commit') or event.get('tag')!=provenance.get('tag') or event.get('releaseId')!=provenance.get('releaseId'):
        return dict(result,reason='Unverified or inconsistent release identity')
    rows=provenance.get('assets',[])
    expected={k:v for k,v in event.get('assets',{}).items() if k.endswith('.zip')}
    if len(rows)!=2 or len(expected)!=2 or {a.get('asset'):'sha256:'+a.get('sha256','') for a in rows}!=expected or any(not a.get('sourceComparisons') or not all(x.get('identical') is True for x in a['sourceComparisons']) for a in rows):
        return dict(result,reason='Missing verified package evidence')
    if manifest_issues:
        return dict(result,classification='C' if all(x in ('Native bridge upgrade required','Unapproved native feature requirements','Unreviewed MAIN-world script') for x in manifest_issues) else 'D',reason='Native contract requires review')
    if event.get('tag')==baseline['qolTag'] and event.get('commit')==baseline['qolCommit'] and event.get('assets')==baseline['assets']:
        return dict(result,classification='A',apkRequired=False,reason='Exact replay of already published APK input; no additional APK required',deviceCertified=False)
    return dict(result,reason='New or rebuilt source/asset identity requires compatibility review; no inferred runtime authorization')
def record(path,event,decision):
    key=hashlib.sha256(json.dumps(event,sort_keys=True,separators=(',',':')).encode()).hexdigest()
    path.mkdir(parents=True,exist_ok=True)
    target=path/(key+'.json')
    receipt={'schema':'android-compatibility-receipt/v1','eventKey':key,'event':event,'decision':decision}
    encoded=json.dumps(receipt,sort_keys=True,indent=2)+'\n'
    if target.exists():
        if target.read_text()!=encoded:raise ValueError('Conflicting evidence for same release identity; review required')
        return target,False
    with target.open('x') as f:f.write(encoded)
    return target,True
def main():
    p=argparse.ArgumentParser();p.add_argument('--event',type=Path,required=True);p.add_argument('--provenance',type=Path,required=True);p.add_argument('--audit',type=Path,required=True);p.add_argument('--ledger',type=Path,required=True);a=p.parse_args()
    e=json.loads(a.event.read_text());pr=json.loads(a.provenance.read_text());audit=json.loads(a.audit.read_text())
    if audit.get('candidate')!=e.get('commit') or audit.get('tag')!=e.get('tag') or audit.get('identityVerified') is not True:raise ValueError('Audit identity mismatch')
    d=decide(e,pr,audit.get('manifestIssues',[]));path,created=record(a.ledger,e,d)
    print(json.dumps({'receipt':str(path),'created':created,'decision':d},indent=2))
if __name__=='__main__':main()
