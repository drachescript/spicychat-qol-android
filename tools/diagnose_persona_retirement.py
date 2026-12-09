#!/usr/bin/env python3
"""Detect possible retirement of legacy Persona adapters. Never remove or register one."""
import argparse,json,re,subprocess
from pathlib import Path
from diagnose_android_adapters import blob,head,clean
PANEL='settings/feature-panels/personas.js'
LOADER='content/generation-metadata-loader.js'
PERSONAS='content/personas.js'
ENGINE='shared/persona-rules.js'
GUARD="account.replaceChildren(new Option('Persona text only',''));const store=await statsApi();"
def inspect(panel,loader,personas,engine,dart):
    signals={
      'nativePanel':all(s in panel for s in ('Review observed native Persona history (desktop / Android)','nativeRead.onclick=','nativeHistorySuggestions(group,nativePeople)','dsqNativePersonaHistoryV1')),
      'legacyStatsReader':all(s in panel for s in ('function statsApi()','shared/your-stats-storage.js','historyButton.onclick=')),
      'legacyGuardAnchorUnique':panel.count(GUARD)==1,
      'nativeHistoryWriter':all(s in loader for s in ("personaHistoryKey='dsqNativePersonaHistoryV1'",'navigator.locks.request(personaHistoryKey','recoveryStorage(\'set\'','epoch===personaSaveEpoch')),
      'strictFallbackReader':all(s in personas for s in ("DS.storageGet('dsqNativePersonaHistoryV1',{strict:true})",'nativeHistoryChoice(group,botId)','current?.scope!==nativeHistoryScope')),
      'sharedEngine':all(s in engine for s in ('function nativeHistoryChoice','function nativeHistorySuggestions','group.limited','r.conflict')),
      'oldGuardInAndroid':"Android: Persona text suggestions only; desktop history unavailable." in dart,
    }
    ready=all(signals[k] for k in ('nativePanel','nativeHistoryWriter','strictFallbackReader','sharedEngine'))
    return {'signals':signals,'recommendation':'reuse-shared-native-history-retain-targeted-desktop-guard' if ready and signals['legacyStatsReader'] else 'manual-review', 'retirementCandidate':ready,'removeExistingGuard':False,'runtimeApproved':False,'remainingProof':['Native storage bridge read/write failure semantics','Cross-WebView concurrent storage updates; navigator.locks alone not established as app-wide','Account isolation and document ownership','Native panel and explicit-rule precedence on actual device','Desktop-only Your Stats calls remain guarded']}
def main():
    p=argparse.ArgumentParser()
    for arg in ('android','baseline','candidate','output'):p.add_argument('--'+arg,type=Path,required=True)
    p.add_argument('--candidate-sha',required=True);a=p.parse_args()
    assert head(a.android)=='4d36f67915af1428f0c4e325b23ee3c32de7dab2' and head(a.baseline)=='9db8b0eaabaea6802ce98caebe21f42101f4d5fe' and head(a.candidate)==a.candidate_sha
    assert all(clean(p) for p in (a.android,a.baseline,a.candidate))
    dart=(a.android/'android_app/lib/services/js_bundle_service.dart').read_text()
    def inspect_repo(repo):
        return inspect(*[(repo/path).read_text() for path in (PANEL,LOADER,PERSONAS,ENGINE)],dart)
    report={'schema':'persona-retirement-diagnostic/v1','baseline':inspect_repo(a.baseline),'candidate':inspect_repo(a.candidate),'source':a.candidate_sha,'fingerprints':{p:blob((a.candidate/p).read_text()) for p in (PANEL,LOADER,PERSONAS,ENGINE)},'publicationAllowed':False}
    a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
    assert not report['baseline']['retirementCandidate']
    assert report['candidate']['retirementCandidate'] and not report['candidate']['removeExistingGuard']
if __name__=='__main__':main()
