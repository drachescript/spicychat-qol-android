#!/usr/bin/env python3
"""Exact 0.3.20 loader review candidate. Generate artifacts only; no admission changes."""
import argparse,difflib,hashlib,json,re,subprocess
from pathlib import Path
from diagnose_android_adapters import head,blob,section
PIN='b7804331855e495c1ee0ef56efc3dd583a1dbd94'
OLD='9db8b0eaabaea6802ce98caebe21f42101f4d5fe'
ANDROID='4d36f67915af1428f0c4e325b23ee3c32de7dab2'
LOADER='content/on-demand-modules.js'
def one(s,a,b):
    if s.count(a)!=1:raise ValueError('Missing or ambiguous loader anchor: '+a[:80])
    return s.replace(a,b,1)
def build(source,dart):
    if blob(source)!='48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97':raise ValueError('Unknown new loader fingerprint')
    part=section(dart,'/on-demand-modules.js')
    # Reuse the actual reviewed two-request queue, not a parallel implementation.
    m=re.search(r"\.replaceFirst\(ensureAnchor, r'''(.*?)'''\)",part,re.S)
    if not m:raise ValueError('Reviewed native queue missing')
    queue=m[1]
    queue=one(queue,'        if (DS.isQolPausedForTab?.()) throw Error("QoL tab is paused");','        if (contextInvalidated || DS.isExtensionContextValid?.() === false) throw Error("Extension context invalidated");\n        if (DS.isQolPausedForTab?.()) throw Error("QoL tab is paused");')
    # Preserve the original old adapter's exclusions; the runtime policy still
    # independently verifies paths and rejects other unsupported desktop modules.
    s=one(source,'  function ensure(name) {',queue.rstrip()+'\n')
    s=one(s,'      if (!globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }','      if (!window.__spicyChatQolAndroidApp && !globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }')
    s=one(s,'      return import(chrome.runtime.getURL(path)).then(() => true);','      return window.__spicyChatQolAndroidApp\n        ? androidLoadOptional(path).then(() => true)\n        : import(chrome.runtime.getURL(path)).then(() => true);')
    s=one(s,'    return list;','    return window.__spicyChatQolAndroidApp ? list.filter(name => !["archive-community-themes", "chat-lorebook-manager", "creator-tools-integration"].includes(name) && !window.__dsAndroidUnavailableOptionalPaths?.includes(MODULES[name])) : list;')
    return s
def main():
    a=argparse.ArgumentParser()
    for x in ('android','baseline','candidate','output'):a.add_argument('--'+x,type=Path,required=True)
    p=a.parse_args()
    assert head(p.android)==ANDROID and head(p.baseline)==OLD and head(p.candidate)==PIN
    source=(p.candidate/LOADER).read_text();old=(p.baseline/LOADER).read_text()
    dart=(p.android/'android_app/lib/services/js_bundle_service.dart').read_text()
    updater=(p.android/'android_app/lib/services/qol_update_service.dart').read_text()
    sync=(p.android/'update_android.ps1').read_text()
    anchor='    const promise = import(chrome.runtime.getURL(path)).then(() => {'
    assert old.count(anchor)==1 and source.count(anchor)==0
    assert anchor in dart and anchor in updater and anchor in sync
    candidate=build(source,dart)
    p.output.mkdir(parents=True,exist_ok=True)
    f=p.output/'review-only-loader.js';f.write_text(candidate)
    subprocess.run(['node','--check',str(f)],check=True)
    (p.output/'loader-review.diff').write_text(''.join(difflib.unified_diff(source.splitlines(True),candidate.splitlines(True),'a/'+LOADER,'b/'+LOADER)))
    result={'schema':'android-loader-review/v1','sourceCommit':PIN,'sourceBlob':blob(source),'oldSourceBlob':blob(old),'blockedGuards':['update_android.ps1','qol_update_service.dart','js_bundle_service.dart'],'runtimeApproved':False,'publicationAllowed':False,'candidateSyntaxPassed':True,'remainingReview':['Exact old/new shape admission in all three guards','Full startup-priority desktop worker and lock behavior','Optional module manifest/native allowlist parity','Real WebView lifecycle, concurrency and document-token validation','Integrated build after actual Android fixes']}
    (p.output/'loader-review.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,indent=2))
if __name__=='__main__':main()
