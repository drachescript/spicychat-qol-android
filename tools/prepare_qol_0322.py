#!/usr/bin/env python3
"""Exact published 0.3.22 partial compatibility review, never automatic admission."""
import argparse,re,json,difflib,subprocess
from pathlib import Path
from diagnose_android_adapters import head,blob,clean,section
from prepare_partial_android_review import merge_three
A='5287ae2b02b4f45be5636e2ebb7cafb972d6edc7'
B='4b81eb7b4345a38b9a5a89a274743e412b35273d'
C='841e57386933f65c92fec5aeac0ae425118a181f'
D='android_app/lib/services/js_bundle_service.dart'
U='android_app/lib/services/qol_update_service.dart'
S='update_android.ps1'
R='android_app/lib/services/android_compatibility_registry.dart'
PAIR=re.compile(r"\(r'''((?:(?!''').)*)''',\s*r'''((?:(?!''').)*)'''\)",re.S)
def one(s,a,b):
    if s.count(a)!=1:raise ValueError('Nonunique anchor '+a[:110])
    return s.replace(a,b,1)
def diff(a,b,p):return ''.join(difflib.unified_diff(a.splitlines(True),b.splitlines(True),'a/'+p,'b/'+p))
def extend(s,old,new,expected):
    marker="'"+old+"'}"
    if s.count(marker)!=expected:raise ValueError('Unexpected fingerprint set '+old)
    return s.replace(marker,"'"+old+"', '"+new+"'}")
def transform(s,pairs):
    for a,b in pairs:s=one(s,a,b)
    return s
def tree(r):
    return {x.split(b'\t',1)[1].decode():x.split(b'\t',1)[0].decode() for x in subprocess.check_output(['git','-C',str(r),'ls-tree','-rz','HEAD']).split(b'\0') if x}
def main():
    p=argparse.ArgumentParser()
    for k in ('android','baseline','candidate','output'):p.add_argument('--'+k,type=Path,required=True)
    a=p.parse_args()
    assert [head(x) for x in (a.android,a.baseline,a.candidate)]==[A,B,C] and all(clean(x) for x in (a.android,a.baseline,a.candidate))
    out=a.output;out.mkdir(parents=True,exist_ok=True)
    def get(r,p):return (r/p).read_text()
    def js(name,s):
        x=out/name;x.write_text(s);subprocess.run(['node','--check',str(x)],check=True)
    dart=get(a.android,D);patched=dart;rows=[];files={}
    ids={}
    for name in ('core','main','generation-metadata-loader','on-demand-modules','chat-export'):
        path='content/'+name+'.js';old=get(a.baseline,path);new=get(a.candidate,path);ids[name]=(blob(old),blob(new))
        f=section(dart,'/'+name+'.js') if name!='chat-export' else ''
        before,after=ids[name]
        if name=='core':
            strict=re.search(r"const strictRestoreAnchor = r'''(.*?)''';",f,re.S)[1]
            legacy=re.search(r"const legacyRestoreAnchor = r'''(.*?)''';",f,re.S)[1]
            pairs=PAIR.findall(f);assert len(pairs)==6
            adapted=transform(one(new,strict,legacy),pairs)
            adapted+=re.search(r"source \+= r'''(.*?)''';",f,re.S)[1]
            js('adapted-core.js',adapted)
            t=extend(f,before,after,2)
            assert t.count("blob == '"+before+"'")==2
            t=t.replace("blob == '"+before+"'","(blob == '"+before+"' || blob == '"+after+"')")
        elif name=='main':
            pairs=PAIR.findall(f);assert len(pairs)==1
            oldacc=re.search(r"const oldAccount = r'''(.*?)''';",f,re.S)[1];newacc=re.search(r"source\.replaceFirst\(oldAccount, r'''(.*?)'''\)",f,re.S)[1]
            js('adapted-main.js',transform(new,pairs+[(oldacc,newacc)]))
            t=extend(f,before,after,2)
        elif name=='generation-metadata-loader':
            oldack=re.search(r"const oldAck = r'''(.*?)''';",f,re.S)[1]
            newack=re.search(r"source\.replaceFirst\(oldAck, r'''(.*?)'''\)",f,re.S)[1]
            m=re.search(r"source\.replaceFirst\(r'''(.*?)''', r'''(.*?)'''\)",f,re.S)
            js('adapted-generation.js',transform(new,[(m[1],m[2]),(oldack,newack),('QoL recovered saved generation evidence.','QoL recovered generation evidence into the retained Android cache.')]))
            t=extend(f,before,after,2)
        elif name=='on-demand-modules':
            for anchor in ('      return import(chrome.runtime.getURL(path)).then(() => true);','      if (!globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }','  function ensure(name) {','    return list;'):assert new.count(anchor)==1,anchor
            t=extend(f,before,after,1)
            up=get(a.android,U);files[U]=(up,extend(up,before,after,1))
            sync=get(a.android,S)
            syncnew=one(sync,"'"+before+"') -and","'"+before+"', '"+after+"') -and")
            # Existing synchronizer checks both exact loader identity and source membership.
            files[S]=(sync,syncnew)
        else:
            nativepath='android_app/assets/native/chat-export-recovery.js';native=get(a.android,nativepath)
            merged,n=merge_three(old,native,new);(out/'export-three-way.txt').write_text(merged)
            # Retain the scoped pending outbox. Do not import desktop ledger rows.
            adapted=one(native,'const merged={...exact,...clean};','const merged={...exact,...clean,modelResponseObserved:true};\n      for(const field of exportModelFields)if(exact[field])merged[field]=exact[field];')
            js('chat-export-recovery-review.js',adapted)
            (out/'native-export-review.diff').write_text(diff(native,adapted,nativepath))
            rows.append({'feature':name,'oldBlob':before,'newBlob':after,'conflicts':n,'status':'review-only native candidate; settings provenance and routing withheld'})
            continue
        patched=one(patched,f,t)
        rows.append({'feature':name,'oldBlob':before,'newBlob':after,'status':'exact-source partial candidate'})
    files[D]=(dart,patched)
    oldcore,newcore=ids['core'];oldloader,newloader=ids['on-demand-modules']
    for path,old,new in [('android_app/tools/android_restore_fixtures.js',oldcore,newcore),('android_app/tools/android_strict_restore_fixtures.js',oldcore,newcore),('android_app/tools/android_optional_loader_fixtures.js',oldloader,newloader)]:
        s=get(a.android,path)
        if path.endswith('android_optional_loader_fixtures.js'):
            t=one(s,"'"+old+"'].includes(hash)","'"+old+"','"+new+"'].includes(hash)")
        else:
            pattern=r"(\b(?:hash|blob)\s*===?\s*'"+old+r"')"
            t,n=re.subn(pattern,lambda m:'('+m[0]+' || '+re.sub(old,new,m[0])+')',s);assert n==1,path
        files[path]=(s,t)
    (out/'partial-runtime-review.diff').write_text(''.join(diff(x,y,p) for p,(x,y) in files.items()))
    reg=get(a.android,R);candidate=reg
    for name in ('privateStorage','multiWebView','retainedStorage','openedLifecycle','localFeatures','reportLinks','reportSettings','legacyChangelog','lazySettings','settingsNavigationCurrent'):
        pattern=r"(?m)^  static const "+name+r" = <String>\{[^}]+\};$"
        m=re.search(pattern,candidate);assert m and m[0].endswith("'0.3.21'};")
        candidate=one(candidate,m[0],m[0][:-2]+", '0.3.22'};")
    (out/'registry-review-only.diff').write_text(diff(reg,candidate,R))
    bt,ct=tree(a.baseline),tree(a.candidate);changed=sorted(k for k in bt.keys()|ct.keys() if bt.get(k)!=ct.get(k))
    other=[]
    for path in ('content/persona-reader.js','content/persona-organizer.js','content/personas.js','settings/feature-panels/personas.js','content/chat-list.js','content/opened-chats.js','content/report-link-collector.js','settings/report-links-card.js','settings/options-section-navigation.js','settings/options-lazy-tab-cleanup.js','settings/options-account-sync.js','settings/features/options-saved-bot-managers.js','content/card-token-main.js','content/favorites-recovery.js','content/favorite-bots.js','content/later-bots.js','content/native-memory-probe.js','content/generation-metadata.js','content/bot-blocking.js','content/core-storage-writers.js','shared/platform-capabilities.js'):
        b=a.baseline/path;c=a.candidate/path
        if not c.is_file():continue
        text=c.read_text()
        other.append({'path':path,'baselineBlob':blob(b.read_text()) if b.is_file() else None,'candidateBlob':blob(text),'changed':not b.is_file() or b.read_text()!=text,'runtimeMessageTypes':sorted(set(re.findall(r'["\'](DS[A-Z_0-9]{5,})["\']',text)))[:80]})
    report={'schema':'android-genuine-review/v2','android':A,'baseline':B,'candidate':C,'changedFiles':changed,'runtimeRelevantPaths':[x for x in changed if x.startswith(('content/','background/','shared/','settings/')) or x in ('manifest.json','options.html','options.js','options.css')],'adapters':rows,'otherAdapters':other,'runtimeApproved':False,'publicationAllowed':False,'registryApplied':False,'manual':['Favorites Recovery native collections and archive search message; no bulk mutations in tests','Memory probe and context meter: account/document/foreground ownership, count-only no automatic reads, no context capacity inference','Changed MAIN card-token bridge and generation metadata provenance','Strict managed settings index repair and storage writer behavior; desktop-only fallback must not run on Android','Native export routing and settings precedence','Persona Reader exact hash unchanged; organizer and caller lifecycle changed']}
    (out/'report.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({**report,'changedFiles':len(changed),'runtimeRelevantPaths':len(report['runtimeRelevantPaths'])},indent=2))
if __name__=='__main__':main()
