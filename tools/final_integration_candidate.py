#!/usr/bin/env python3
"""Offline synthetic release rehearsal; never approves an actual release."""
import argparse,json,re,subprocess
from pathlib import Path
from compatibility_decision import BASE,decide,record
from audit_android_compatibility import manifest_contract,normalized_manifest
def git(root,*args):return subprocess.check_output(['git','-C',str(root),*args],text=True).strip()
def main():
    p=argparse.ArgumentParser()
    for name in ('qol','android','evidence'):p.add_argument('--'+name,type=Path,required=True)
    a=p.parse_args()
    assert git(a.qol,'rev-parse','HEAD')==BASE['qolCommit'] and not git(a.qol,'status','--porcelain')
    manifest=a.qol/'manifest.json';old=json.loads(manifest.read_text())
    text=manifest.read_text();assert text.count('"version": "0.3.19"')==1
    manifest.write_text(text.replace('"version": "0.3.19"','"version": "0.3.20"'))
    new=json.loads(manifest.read_text())
    assert git(a.qol,'diff','--name-only')=='manifest.json'
    assert normalized_manifest(old)==normalized_manifest(new) and not manifest_contract(new)
    assert manifest_contract(dict(new,androidCompatibility={'minBridgeVersion':2}))
    assert manifest_contract(dict(new,androidCompatibility={'futureContract':True}))
    event={'schema':'synthetic-lab-only','tag':'v0.3.20','commit':'synthetic','releaseId':None,'assets':{}}
    decision=decide(event,{})
    assert decision['classification']=='D' and decision['apkRequired'] is None
    a.evidence.mkdir(parents=True,exist_ok=True)
    receipt,created=record(a.evidence/'synthetic-ledger',event,decision);assert created
    assert not record(a.evidence/'synthetic-ledger',event,decision)[1]
    try:record(a.evidence/'synthetic-ledger',event,dict(decision,classification='A'))
    except ValueError:pass
    else:raise AssertionError('Conflicting receipt accepted')
    # Test-only registration of a version-only clone, in a disposable checkout.
    registry=a.android/'android_app/lib/services/android_compatibility_registry.dart'
    candidate,n=re.subn(r"'0\.3\.19'\};",lambda m:"'0.3.19', '0.3.20'};",registry.read_text())
    assert n==11,n
    registry.write_text(candidate)
    t=a.android/'android_app/test/android_compatibility_registry_test.dart'
    c=t.read_text().replace("'0.3.20', '0.3.99'","'0.3.21', '0.3.99'")
    c,n2=re.subn(r"'0\.3\.19'\}\)\);",lambda m:"'0.3.19', '0.3.20'}));",c)
    assert n2==n,n2
    t.write_text(c)
    t=a.android/'android_app/test/android_private_storage_test.dart'
    c=t.read_text().replace("'0.3.20'","'0.3.21'")
    anchor="    expect(AndroidPrivateStorage.supportsVersion('0.3.19'), isTrue);"
    assert c.count(anchor)==1
    t.write_text(c.replace(anchor,anchor+"\n    expect(AndroidPrivateStorage.supportsVersion('0.3.20'), isTrue);"))
    report={'schema':'synthetic-compatibility-integration/v1','sourceBaseline':BASE['qolCommit'],'androidBaseline':BASE['androidCommit'],'candidateVersion':'0.3.20','published':False,'synthetic':True,'versionOnly':True,'newRegistryAdmissions':n,'decision':decision,'negativeManifestCases':2,'runtimeApproval':False,'productionAllowed':False}
    (a.evidence/'synthetic-report.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report,indent=2))
if __name__=='__main__':main()
