#!/usr/bin/env python3
"""Genuine 0.3.21 review-only patch generator. Exact release identities; never deploy."""
import argparse,json,re,difflib,subprocess,hashlib
from pathlib import Path
from diagnose_android_adapters import blob,head,clean,section
from prepare_partial_android_review import merge_three
APK='5512cb5a797fdbcf72f668be4f733d2081855ad1'
OLD='b7804331855e495c1ee0ef56efc3dd583a1dbd94'
NEW='4b81eb7b4345a38b9a5a89a274743e412b35273d'
DART='android_app/lib/services/js_bundle_service.dart'
UP='android_app/lib/services/qol_update_service.dart'
REG='android_app/lib/services/android_compatibility_registry.dart'
CORE='8672100c0e683f6983cc3d90a4e6496660f9bcc8'
MAIN='6931e8e9b55bdaa1d5bd455cd4b8a95e4314b38e'
GEN='06e14922a62cfb59cdd61693798131f267ed0cd3'
PERSONA='5392c9cf19b1edc2f2853bdfdfbd9ac269d007b2'
LOADER='9c83bb40a0be908cb2b4ef7094a5ff242b8e2ee8'
EXPORT='9e3a2d9f1676c729a92f409581dc4dfca7ae2c2e'
READER='8aee1d1fbb1aac91a7fbb1dca68c95efac550052'
PAIR=re.compile(r"\(r'''((?:(?!''').)*)''',\s*r'''((?:(?!''').)*)'''\)",re.S)
def one(s,a,b):
    if s.count(a)!=1:raise ValueError('Anchor changed or ambiguous: '+a[:120])
    return s.replace(a,b,1)
def dif(a,b,path):
    return ''.join(difflib.unified_diff(a.splitlines(True),b.splitlines(True),'a/'+path,'b/'+path))
def jscheck(p):subprocess.run(['node','--check',str(p)],check=True)
def append_hash(s,old,new):
    return one(s,"'"+old+"'}.contains(blob)","'"+old+"', '"+new+"'}.contains(blob)")
def extend_eq(s,old,new):
    return one(s,"blob == '"+old+"'","(blob == '"+old+"' || blob == '"+new+"')")
def adapt_pairset(raw,pairs):
    for a,b in pairs:
        raw=one(raw,a,b)
    return raw
def main():
    p=argparse.ArgumentParser()
    for k in ('android','baseline','candidate','output'):p.add_argument('--'+k,type=Path,required=True)
    a=p.parse_args()
    assert head(a.android)==APK and head(a.baseline)==OLD and head(a.candidate)==NEW
    assert all(clean(x) for x in (a.android,a.baseline,a.candidate))
    out=a.output;out.mkdir(parents=True,exist_ok=True)
    def get(repo,path):return (repo/path).read_text()
    source={k:get(a.candidate,k) for k in ['content/core.js','content/main.js','content/generation-metadata-loader.js','settings/feature-panels/personas.js','content/on-demand-modules.js','content/chat-export.js','content/persona-reader.js']}
    for path,h in zip(source,(CORE,MAIN,GEN,PERSONA,LOADER,EXPORT,READER)):assert blob(source[path])==h,path
    orig=get(a.android,DART);dart=orig;rows=[]
    # Native strict restoration now needs a separate anchor shape. Keep old source
    # exact and do not remove upstream strict initial hydration.
    f=section(orig,'/core.js');pairs=PAIR.findall(f);assert len(pairs)==6
    strict_old='    const result = await DS.storageGet(["settings", ...keys], {strict:true});'
    strict_legacy='    const result = await DS.storageGet(["settings", ...keys]);'
    assert strict_legacy in pairs[1][0] and source['content/core.js'].count(strict_old)==1
    assert source['content/core.js'].count('...(lifecycle?.managed ? [] : [ADAPTIVE_PROTECTED_KEY])\n    ], {strict:true});')==1
    corepairs=pairs[:];corepairs[1]=(one(pairs[1][0],strict_legacy,strict_old),pairs[1][1])
    adapted=adapt_pairset(source['content/core.js'],corepairs)
    # Scope bridge is preserved from 0.3.20 and remains exact-source-specific.
    scope=re.search(r"source \+= r'''(.*?)''';",f,re.S)[1]
    adapted+=scope
    x=out/'adapted-core.js';x.write_text(adapted);jscheck(x)
    new=append_hash(f,'4422b4a47b6d806881fb68c9805a53547a72a39b',CORE)
    # Build the second tuple's legacy anchor explicitly only for the new source;
    # no source normalization or temporary weakening of upstream strict reads.
    marker='        if (replacements.every((pair) => source.split(pair.$1).length == 2)) {'
    added="        if (blob == '"+CORE+"') {\n          const legacyReadAnchor = r'''"+strict_legacy+"''';\n          const strictReadAnchor = r'''"+strict_old+"''';\n          replacements[1] = (replacements[1].$1.replaceFirst(legacyReadAnchor, strictReadAnchor), replacements[1].$2);\n        }\n"
    new=one(new,marker,added+marker);new=extend_eq(new,'4422b4a47b6d806881fb68c9805a53547a72a39b',CORE)
    dart=one(dart,f,new);rows.append({'feature':'core','anchors':6,'changedAnchor':'strict storageGet now upstream','scopeBridgePreserved':True})
    # Main has the special account-reset gate in a nested exact set.
    f=section(orig,'/main.js');old='4dffccfc4039cca25ebc11413cb0e8b2e117c142';prev='f6f011ff8b61c49d5364a4ad055a36bfeeba584b'
    assert f.count("'"+prev+"'}.contains(blob)")==2
    new=f.replace("'"+prev+"'}.contains(blob)","'"+prev+"', '"+MAIN+"'}.contains(blob)")
    pmain=PAIR.findall(f);assert len(pmain)==1
    m=re.search(r"const oldAccount = r'''(.*?)''';",f,re.S);n=re.search(r"source\.replaceFirst\(oldAccount, r'''(.*?)'''\)",f,re.S)
    adapted=adapt_pairset(source['content/main.js'],pmain+[(m[1],n[1])]);x=out/'adapted-main.js';x.write_text(adapted);jscheck(x)
    dart=one(dart,f,new);rows.append({'feature':'main','anchors':2})
    # Both model acknowledgement shapes must survive the new retry/outbox logic.
    f=section(orig,'/generation-metadata-loader.js');prev='ef236b123f9bbe0755ae8ea23ae6308debe54fb8'
    new=extend_eq(append_hash(f,prev,GEN),prev,GEN)
    first="row.accountScope&&modelFields.some(k=>!!row[k])?reply.ledgerSaved===1:reply.retained===1"
    first_new="row.accountScope&&modelFields.some(k=>!!row[k])&&!window.__spicyChatQolAndroidApp?reply.ledgerSaved===1:reply.retained===1"
    second='result?.ok&&result.ledgerSaved===rows.length'
    second_new='result?.ok&&(window.__spicyChatQolAndroidApp?result.retained===rows.length:result.ledgerSaved===rows.length)'
    adapted=adapt_pairset(source['content/generation-metadata-loader.js'],[(first,first_new),(second,second_new),('QoL recovered saved generation evidence.','QoL recovered generation evidence into the retained Android cache.')])
    x=out/'adapted-generation.js';x.write_text(adapted);jscheck(x);dart=one(dart,f,new);rows.append({'feature':'generation-metadata','anchors':3,'manual':'full queue persistence/concurrency remains to test'})
    f=section(orig,'settings/feature-panels/personas.js');prev='cbf62443298c9c80d5d9ae7a1d80dc2f86dcb0f1'
    new=append_hash(f,prev,PERSONA)
    pair=re.search(r"source\.replaceFirst\(r'''(.*?)''', r'''(.*?)'''\)",f,re.S)
    adapted=one(source['settings/feature-panels/personas.js'],pair[1],pair[2]);x=out/'adapted-persona-settings.js';x.write_text(adapted);jscheck(x)
    dart=one(dart,f,new);rows.append({'feature':'persona-settings','anchors':1,'manual':'new analytics/reader dependencies and storage scope'})
    # New loader fingerprint in three existing independent gates. Do NOT admit
    # Persona Reader as a supported module until its native contract is reviewed.
    f=section(orig,'/on-demand-modules.js');prev='48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97'
    assert source['content/on-demand-modules.js'].count('      return import(chrome.runtime.getURL(path)).then(() => true);')==1
    assert source['content/on-demand-modules.js'].count('      if (!globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }')==1
    new=one(f,"loaderBlob == '"+prev+"'","(loaderBlob == '"+prev+"' || loaderBlob == '"+LOADER+"')")
    dart=one(dart,f,new)
    up=get(a.android,UP);upnew=one(up,"loaderBlob == '"+prev+"'","(loaderBlob == '"+prev+"' || loaderBlob == '"+LOADER+"')")
    sync=get(a.android,'update_android.ps1');syncnew=one(sync,"$LoaderBlob -eq '"+prev+"'","($LoaderBlob -eq '"+prev+"' -or $LoaderBlob -eq '"+LOADER+"')")
    syncnew=one(syncnew,"$BundleSource.Contains('"+prev+"')","($BundleSource.Contains('"+prev+"') -and $BundleSource.Contains('"+LOADER+"'))")
    rows.append({'feature':'optional-loader','anchors':2,'gates':3,'manual':'Persona Reader admission withheld; new dependency graph must be tested'})
    # Three-way merge the current native adapter and upstream changes. If the
    # upstream background lookup conflicts with local outbox logic, retain local
    # behavior and make only the conservative imported-scope fence addition.
    nativepath='android_app/assets/native/chat-export-recovery.js'
    oldexport=get(a.baseline,'content/chat-export.js');native=get(a.android,nativepath)
    merged,conflicts=merge_three(oldexport,native,source['content/chat-export.js'])
    (out/'export-three-way.txt').write_text(merged)
    assert "!['actualModel','responseEngine','conflictingModel']" in native
    # Native pending rows are only for identity.scope, not importedScope.
    # Detect scope change conservatively; never introduce desktop ledger lookup.
    oldfence='after?.scope!==identity.scope||!exportSameChat(ids)||DS.canStartForegroundWork?.()===false'
    newfence='after?.scope!==identity.scope||after?.importedScope!==current.importedScope||!exportSameChat(ids)||DS.canStartForegroundWork?.()===false'
    updated=one(native,oldfence,newfence)
    x=out/'chat-export-recovery-review.js';x.write_text(updated);jscheck(x)
    rows.append({'feature':'native-export','mergeConflicts':conflicts,'alreadyHandled':'Toolkit label no longer suppresses recovery','proposed':'conservative imported-scope change fence','manual':'Native export reads scoped pending evidence, not desktop model ledger; exact adapter routing and model provenance review needed'})
    # Registry proposal is separate, never applied by this lab. Old reviewed
    # version membership and all version-specific export gates remain untouched.
    reg=get(a.android,REG);proposal=reg
    for name in ('privateStorage','multiWebView','retainedStorage','openedLifecycle','localFeatures','reportLinks','reportSettings','legacyChangelog','lazySettings','settingsNavigationCurrent'):
        pattern=r"(?m)^  static const "+name+r" = <String>\{([^}]+)\};$"
        m=re.search(pattern,proposal);assert m and m[1].endswith("'0.3.20'"),name
        proposal=one(proposal,m[0],m[0][:-2]+", '0.3.21'};")
    (out/'registry-review-only.diff').write_text(dif(reg,proposal,REG))
    # Patch old tests only in scratch so they exercise the new exact strict
    # anchor and new exact loader hash. No test weakens rejection behavior.
    files={DART:(orig,dart),UP:(up,upnew),'update_android.ps1':(sync,syncnew)}
    for path in ['android_app/tools/android_restore_fixtures.js','android_app/tools/android_strict_restore_fixtures.js']:
        s=get(a.android,path)
        if 'for(const [,old,next] of pairs)' in s:
            k='for(const [,old,next] of pairs)'
            t=one(s,k,"if(hash==='"+CORE+"')pairs[1][1]=pairs[1][1].replace("+json.dumps(strict_legacy)+","+json.dumps(strict_old)+");\n"+k)
        else:
            k='for(const [,a,b] of pairs)'
            t=one(s,k,"if(blob==='"+CORE+"')pairs[1][1]=pairs[1][1].replace("+json.dumps(strict_legacy)+","+json.dumps(strict_old)+");\n"+k)
        files[path]=(s,t)
    path='android_app/tools/android_optional_loader_fixtures.js';s=get(a.android,path)
    t=one(s,"if(hash!=='"+prev+"'){","if(!['"+prev+"','"+LOADER+"'].includes(hash)){")
    # ensureWithDependencies wraps the result; test dedup by native call count,
    # not promise reference for dependent modules.
    files[path]=(s,t)
    patch=''.join(dif(before,after,path) for path,(before,after) in files.items())
    (out/'partial-runtime-review.diff').write_text(patch)
    def tree(root):
        return {r.split(b'\t',1)[1].decode():r.split(b'\t',1)[0].decode() for r in subprocess.check_output(['git','-C',str(root),'ls-tree','-rz','HEAD']).split(b'\0') if r}
    bt,ct=tree(a.baseline),tree(a.candidate);changed=sorted(k for k in bt.keys()|ct.keys() if bt.get(k)!=ct.get(k))
    # Carry forward earlier per-feature diagnostics with exact source comparisons.
    extra=[]
    for path in ('content/chat-list.js','content/opened-chats.js','content/report-link-collector.js','settings/report-links-card.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js','content/story-reading-layout.js','content/creation-bulk-input.js','content/chat-lorebook-suggestions.js','content/card-token-main.js','shared/persona-rules.js','shared/sync-service.js','settings/options-feature-availability.js'):
        b=get(a.baseline,path);c=get(a.candidate,path);extra.append({'path':path,'changed':b!=c,'baselineBlob':blob(b),'candidateBlob':blob(c)})
        if path=='content/chat-list.js':
            pairs=PAIR.findall(section(orig,'/chat-list.js'));assert len(pairs)==5
            x=out/'adapted-chat-list.js';x.write_text(adapt_pairset(c,pairs));jscheck(x)
    report={'schema':'android-genuine-review/v1','publishedAndroid':APK,'reviewedQoL':OLD,'candidate':NEW,'changedFiles':changed,'adapterReview':rows,'otherAdapterChecks':extra,'personaReader':{'fingerprint':READER,'requiresReview':['DS_PERSONA_RENDERED_SNAPSHOT','DS_PERSONA_RENDERED_SNAPSHOT_READ','DS_FETCH_PERSONA_IMAGE_DATA_URL','native helper ownership and cancellation','attachment hydration unknown vs none','dependency order and exact module admission'],'admissionAdded':False},'runtimeApproved':False,'publicationAllowed':False,'registryPatchApplied':False,'exportRouted':False,'limitations':['Partial scratch runtime patch, not a complete APK implementation','No version change, no new optional module permission, no active registry changes','Source comparisons and isolated tests do not certify real WebView behavior']}
    (out/'report.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({**report,'changedFiles':len(changed)},indent=2))
if __name__=='__main__':main()
