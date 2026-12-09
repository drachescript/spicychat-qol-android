#!/usr/bin/env python3
"""Historical oracle comparison, not proof of future automatic adaptation."""
import argparse,json,difflib,re,subprocess
from pathlib import Path
from diagnose_android_adapters import PLAN,head,blob,section
from prepare_partial_android_review import merge_three
ORACLE='5512cb5a797fdbcf72f668be4f733d2081855ad1'
QOL='b7804331855e495c1ee0ef56efc3dd583a1dbd94'
DART='android_app/lib/services/js_bundle_service.dart'
REG='android_app/lib/services/android_compatibility_registry.dart'
def exact_lines(a,b):
    a=a.splitlines();b=b.splitlines()
    equal=sum(x.size for x in difflib.SequenceMatcher(None,a,b,autojunk=False).get_matching_blocks())
    return {'candidateLines':len(a),'oracleLines':len(b),'equalOrderedLines':equal,'oracleLineCoverage':round(equal/len(b)*100,2) if b else None,'exact':a==b}
def registry(s):
    return {k:set(re.findall(r"'([^']+)'",v)) for k,v in re.findall(r'static const (\w+) = <String>\{([^}]+)\};',s)}
def recovery_candidate(source):
    # Newly learned from the manual 0.3.20 fix. Exact replay, not generalized admission.
    old='result?.ok&&result.ledgerSaved===rows.length'
    new='result?.ok&&(window.__spicyChatQolAndroidApp?result.retained===rows.length:result.ledgerSaved===rows.length)'
    msg='QoL recovered saved generation evidence.'
    if source.count(old)!=1 or source.count(msg)!=1:raise ValueError('Recovery acknowledgement shape changed')
    return source.replace(old,new,1).replace(msg,'QoL recovered generation evidence into the retained Android cache.',1)
def main():
    p=argparse.ArgumentParser()
    for arg in ('android','oracle','baseline','candidate','diagnostics','output'):p.add_argument('--'+arg,type=Path,required=True)
    a=p.parse_args()
    assert head(a.android)==PLAN['android'] and head(a.oracle)==ORACLE and head(a.baseline)==PLAN['reviewedQoL'] and head(a.candidate)==QOL
    a.output.mkdir(parents=True,exist_ok=True)
    report=json.loads((a.diagnostics/'report.json').read_text());assert report['candidate']==QOL
    before=(a.android/DART).read_text();after=(a.oracle/DART).read_text()
    rows=[]
    for row in report['rows']:
        if row['id'] in ('shared-storage','opened-and-account-lifecycle','generation-metadata'):
            f=next(x for x in PLAN['features'] if x['id']==row['id'])
            proposed=row['fingerprintProposal'];actual=section(after,f['selector'])
            rows.append({'feature':row['id'],'fingerprint':proposed,'presentInActualAdapter':bool(proposed and proposed in actual)})
    assert len(rows)==3 and all(x['presentInActualAdapter'] for x in rows)
    merges=[]
    for fid,real in [('native-export','android_app/assets/native/chat-export-recovery.js'),('settings-navigation','android_app/assets/native/options-nav-current.js')]:
        f=next(x for x in PLAN['features'] if x['id']==fid)
        original=(a.baseline/f['path']).read_text();native=(a.android/f['native']).read_text();upstream=(a.candidate/f['path']).read_text()
        merged,conflicts=merge_three(original,native,upstream);actual=(a.oracle/real).read_text()
        item={'feature':fid,'conflicts':conflicts,**exact_lines(merged,actual)}
        merges.append(item)
        (a.output/(fid+'-remaining.diff')).write_text(''.join(difflib.unified_diff(merged.splitlines(True),actual.splitlines(True),'generated/'+fid,'published/'+real)))
    oldreg=registry((a.android/REG).read_text());newreg=registry((a.oracle/REG).read_text())
    changes=[{'gate':name,'added':sorted(v-oldreg.get(name,set())),'removed':sorted(oldreg.get(name,set())-v),'newSet':name not in oldreg} for name,v in newreg.items() if v!=oldreg.get(name,set())]
    assert all(x['added']==['0.3.20'] and not x['removed'] for x in changes)
    loader=(a.candidate/'content/generation-metadata-loader.js').read_text()
    adapted=(a.diagnostics/'adapted/content/generation-metadata-loader.js').read_text()
    recovered=recovery_candidate(adapted);f=a.output/'generation-recovery-review.js';f.write_text(recovered)
    subprocess.run(['node','--check',str(f)],check=True)
    (a.output/'generation-recovery-review.diff').write_text(''.join(difflib.unified_diff(adapted.splitlines(True),recovered.splitlines(True),'before','review-only-after')))
    native=(a.oracle/'android_app/lib/services/android_local_feature_storage.dart').read_text()
    required={'accountScopeValidation':"static bool accountScope" in native,'oldAccountIsolation':"oldAccount != incomingAccount" in native,'legacyConflictRejection':"Do not relabel legacy model evidence" in native,'retainedAccountEquality':"value['accountScope'] != row['accountScope']" in native,'coreObservedScopeBridge':"DS.readObservedAccountScope=async()=>{" in after,'recoveryAck':"result.retained===rows.length" in after}
    assert all(required.values())
    output={'schema':'android-production-oracle-comparison/v1','oracle':ORACLE,'candidate':QOL,'fingerprints':rows,'nativeMergeComparisons':merges,'registryChanges':changes,'newNativeRequirements':required,'learnedRecoverySyntaxPassed':True,'runtimeApproved':False,'publicationAllowed':False,'limitations':['Oracle used for historical replay only; not an independent prediction','Ordered line coverage is not percentage of manual work saved or semantic equivalence','No active registry or native implementation changes']}
    (a.output/'comparison.json').write_text(json.dumps(output,indent=2)+'\n');print(json.dumps(output,indent=2))
if __name__=='__main__':main()
