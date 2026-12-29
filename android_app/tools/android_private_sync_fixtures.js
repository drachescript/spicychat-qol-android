"use strict";
// Exercise actual bridge functions. Native vault and cloud are mocked;
const assert = require("node:assert/strict");
const fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const {webcrypto: crypto} = require("node:crypto");
async function test(file) {
  const source=fs.readFileSync(file,"utf8");
  const scope=Buffer.from(await crypto.subtle.digest("SHA-256",new TextEncoder().encode("dsq-your-stats-native-account-v1:native-test"))).toString("hex");
  const state={accountId:"cloud",deviceId:"phone",automatic:true,paused:false},auth={token:"test"};
  const config={role:"receiver",scope,cloudAccount:"cloud",deviceId:"phone",interval:15};
  const password="fixture passphrase only";
  const data={dsqScannerSyncConfigV1:config,dsqIdleReadConfigV1:{mode:"disabled"},dsqSharedScannerJobV2:{phase:"paused",key:scope}};
  const cloud={};let writes=0,nativeId="native-test";
  let nativeReads=0;const vaultKeys=new Map();
  const window={__spicyChatQolBundledVersion:"0.3.33",DragonScriptQoL:{readPersonaHistoryAccount:async()=>nativeId,readAndroidScanner:async()=>{nativeReads++;throw Error("Unexpected native read");}},flutter_inappwebview:{callHandler:async(_name,request)=>{
    const r=JSON.parse(request);
    if(r.action==="get")return {ok:true,present:true};
    if(r.action==="decrypt"||r.action==="encrypt"){
      const parts=JSON.parse(r.id.replace(/^for-you:/,"")),scope=parts[2],fy=r.id.startsWith("for-you:"),aad=Buffer.from(r.aad,"base64").toString("utf8");
      const uuid="[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}",part="(?:manifest:"+uuid+"|shard:(?:[0-9]|1[0-8]))",chunk=uuid+":(?:[0-9]|1[0-8]):(?:[1-9]|1[0-9])";
      assert.ok(fy?aad==="qol-private-for-you-v1:"+scope||new RegExp("^qol-private-for-you-chunks-v2:"+scope+":"+chunk+"$").test(aad)||new RegExp("^qol-private-record-shards-v1:(?:forYou|forYouCausal):"+scope+":"+part+"$").test(aad):new RegExp("^qol-private-(?:scanner|persona-corrections|persona-library)-v1:"+scope+":"+chunk+"$").test(aad)||new RegExp("^qol-private-record-shards-v1:(?:scanner|scannerCausal|personaCorrectionsCausal):"+scope+":"+part+"$").test(aad),"native vault AAD");
      const vaultKey=r.id+"|"+r.salt;const k=vaultKeys.get(vaultKey)||await crypto.subtle.deriveKey({name:"PBKDF2",salt:Buffer.from(r.salt,"base64"),iterations:600000,hash:"SHA-256"},await crypto.subtle.importKey("raw",new TextEncoder().encode(password),"PBKDF2",false,["deriveKey"]),{name:"AES-GCM",length:256},false,["encrypt","decrypt"]);
      vaultKeys.set(vaultKey,k);
      const value=await crypto.subtle[r.action]({name:"AES-GCM",iv:Buffer.from(r.iv,"base64"),additionalData:Buffer.from(r.aad,"base64")},k,Buffer.from(r.data,"base64"));
      return {ok:true,data:Buffer.from(value).toString("base64")};
    }
    return {ok:true};
  }}};window.top=window;
  const ctx=vm.createContext({window,crypto,TextEncoder,TextDecoder,Blob,CompressionStream,DecompressionStream,btoa,atob,Uint8Array,Date,console,structuredClone,
    storageGet:async keys=>Object.fromEntries(keys.filter(k=>Object.hasOwn(data,k)).map(k=>[k,data[k]])),
    storageSet:async values=>{Object.assign(data,values);return true;},storageRemove:async keys=>{keys.forEach(k=>delete data[k]);return true;},
    getSyncContext:async()=>({state,auth}),getCloudBackoff:async()=>({}),syncForeground:()=>true,IS_ANDROID_OPTIONS:false,
    randomUuid:()=>crypto.randomUUID(),equalValue:(a,b)=>JSON.stringify(a)===JSON.stringify(b),safeErrorMessage:e=>e.message,now:()=>Date.now(),
    api:async(_url,options)=>{if(options.method==="POST"){writes++;Object.assign(cloud,options.body.changes);for(const key of options.body.deletedKeys||[])delete cloud[key];return {revision:2};}return {revision:1,changes:cloud,deletedKeys:[],hasMore:false};},
    document:{activeElement:null},navigator:{locks:{request:async(_name,_opts,cb)=>cb({})}},scope,password,config,data,
    chrome:{storage:{local:{get:async keys=>Object.fromEntries(keys.map(k=>[k,data[k]]))}}}});
  const rpStart=source.indexOf("  function localRpKey("),rpEnd=source.indexOf("  function canAutoUpload(",rpStart);
  if(rpStart>=0){
    const rp=vm.createContext({parseListDataKey:()=>null,allowedKeySet:p=>p?.allowedKeys?new Set(p.allowedKeys):null});
    vm.runInContext(source.slice(rpStart,rpEnd),rp);
    for(const prefix of ["dsqRpConfigV1:","dsqRpEvidenceV1:","dsqRpStageV1:"]){
      for(const key of [prefix+scope,"dsSettingV1:"+prefix+scope]){
        rp.key=key;
        assert.equal(vm.runInContext("keyAllowed({allowedKeys:[key]},key)",rp),false);
        assert.equal(vm.runInContext("Object.keys(filterChangesForDevice({[key]:1,ordinary:true},[key],{}).changes).join(',')",rp),"ordinary");
        assert.equal(vm.runInContext("filterChangesForDevice({},[key],{}).deletedKeys.length",rp),0);
      }
    }
    console.log("PASS RP private records cannot enter ordinary cloud synchronization");
  }
  const guardStart=source.indexOf("  function requireSafeRemovalBatch("),guardEnd=source.indexOf("  const cloudLedgerBaselines",guardStart);
  assert(guardStart>=0&&guardEnd>guardStart);
  vm.runInContext(source.slice(guardStart,guardEnd),ctx);
  assert.throws(()=>vm.runInContext("requireSafeRemovalBatch('blockedBots',5000,4821)",ctx),/4821 removals require explicit reconciliation/);
  vm.runInContext("requireSafeRemovalBatch('blockedBots',5000,1)",ctx);
  const start=source.indexOf("  const SCANNER_SYNC_CONFIG ="),end=source.indexOf("  async function handleAndroidSyncMessage",start);
  assert(start>=0&&end>start);
  vm.runInContext(source.slice(start,end),ctx);
  const run=expression=>vm.runInContext(expression,ctx);
  const snapshot={version:1,account:scope,exportedAt:1700000000000,usage:null,favorites:{version:1,checkedAt:1700000000000,ids:["abcdefab-cdef-abcd-efab-cdefabcdefab"]},collections:null,metadata:null,inventory:null};
  ctx.snapshot=snapshot;
  const encrypted=await run("scannerEncrypt(scope,snapshot,{password})");ctx.encrypted=encrypted;
  assert.equal((await run("scannerDecrypt(scope,encrypted,{password})")).favorites.ids[0],snapshot.favorites.ids[0]);
  await assert.rejects(run("scannerDecrypt(scope,encrypted,{password:'incorrect passphrase'})"),/key does not match/);
  if(source.includes("async function shardEncrypt")){
    const shards=await run('shardEncrypt(scope,snapshot,{password},"scanner",null)');
    ctx.shards=shards;
    assert.equal(shards.manifest.version,2);
    assert.equal(shards.chunks.length,19);
    assert.equal((await run('scannerDecrypt(scope,shards,{password})')).favorites.ids[0],snapshot.favorites.ids[0]);
    const same=await run('shardEncrypt(scope,snapshot,{password},"scanner",shards)');
    assert.equal(same.reusedShards,19);
    ctx.tampered=structuredClone(shards);ctx.tampered.chunks[0].cipher=ctx.tampered.chunks[1].cipher;
    await assert.rejects(run('scannerDecrypt(scope,tampered,{password})'),/does not match/);
    ctx.badScope="b".repeat(64);
    await assert.rejects(run('scannerDecrypt(badScope,structuredClone(shards),{password})'));
    const native=await run('shardEncrypt(scope,snapshot,{id:scannerVaultId(config)},"scanner",null)');ctx.nativeShards=native;
    assert.equal((await run('scannerDecrypt(scope,nativeShards,{id:scannerVaultId(config)})')).favorites.ids[0],snapshot.favorites.ids[0]);
    console.log("PASS authenticated record shard reuse, tampering and account isolation");
  }
  const prefix="qolPrivateScannerV1_"+scope;cloud[prefix]=encrypted.manifest;encrypted.chunks.forEach((c,i)=>cloud[prefix+"_"+i]=c);
  assert.equal((await run("autoScannerRun({explicit:true})")).downloaded,true);
  assert.equal(data["dsqScannerImportedV1:"+scope].favorites.ids[0],snapshot.favorites.ids[0]);
  assert.equal(data.dsqSharedScannerJobV2.phase,"paused");
  assert.equal(writes,0);
  if(source.includes("async function scannerCausalValidate")){
    // A genuine authenticated v3 receiver import replaces complete membership,
    // without running a scanner or uploading the receiver's local state.
    ctx.emptySnapshot={...snapshot,favorites:{...snapshot.favorites,ids:[]}};
    const seed=await run("scannerCausalSeed(scope,snapshot)");ctx.seed=seed;
    const removed=await run('scannerCausalValidate(scope,{...emptySnapshot,causal:{version:1,records:Object.fromEntries(Object.entries(seed.causal.records).map(([id,op])=>[id,{rev:crypto.randomUUID(),deleted:true,hash:""}]))}})');
    ctx.removed=removed;
    const causal=await run('shardEncrypt(scope,removed,{id:scannerVaultId(config)},"scannerCausal",null)');
    assert.equal(causal.manifest.version,3);
    cloud[prefix]=causal.manifest;causal.chunks.forEach((c,i)=>cloud[prefix+"_"+i]=c);
    delete data.dsqScannerCloudCacheV1;
    assert.equal((await run("autoScannerRun({explicit:true})")).downloaded,true);
    assert.equal(data["dsqScannerImportedV1:"+scope].favorites.ids.length,0);
    assert.equal(data.dsqScannerSyncStatusV1.causalFormat,3);
    assert.equal(writes,0);assert.equal(nativeReads,0);
    cloud[prefix]=encrypted.manifest;encrypted.chunks.forEach((c,i)=>cloud[prefix+"_"+i]=c);
    delete data.dsqScannerCloudCacheV1;
    assert.equal((await run("autoScannerRun({explicit:true})")).ok,false);
    assert.equal(data["dsqScannerImportedV1:"+scope].favorites.ids.length,0);
    assert.equal(writes,0);
    delete data.dsqScannerSyncStatusV1; // isolate later legacy transport fixtures
    console.log("PASS authenticated causal scanner receive-only deletion and downgrade protection");
  }
  if(source.includes("async function runAndroidScannerSlice")){
    await run("runAndroidScannerSlice()");
    assert.equal(nativeReads,0);
    assert.equal(data.dsqSharedScannerJobV2.phase,"paused");
    data.dsqScannerSyncConfigV1={...config,role:"off"};
    await run("runAndroidScannerSlice()");
    assert.equal(nativeReads,0);
    data.dsqScannerSyncConfigV1=config;
    if(source.includes("runAndroidScannerSliceOwned")){
      data.dsqScannerSyncConfigV1={...config,role:"local"};
      data.dsqIdleReadConfigV1={key:scope,mode:"manual",metadata:true,history:false};
      data.dsqSharedScannerJobV2={id:"fixture-job",key:scope,phase:"queued",tasks:{metadata:{state:"pending",done:0}},manual:true,requests:0};
      data["dsqIdleFavoritesV1:"+scope]=snapshot.favorites;
      window.DragonScriptQoL.readAndroidScanner=async(action,args)=>{nativeReads++;assert.equal(action,"botMetadata");assert.equal(args.botId,snapshot.favorites.ids[0]);return {ok:true,name:"fixture bot",title:"fixture title"};};
      await run("runAndroidScannerSlice()");
      assert.equal(data.dsqSharedScannerJobV2.phase,"finished");
      assert.equal(nativeReads,1);
      assert.equal(data["dsqScannerMetadataV2:"+scope].rows[snapshot.favorites.ids[0]].name,"fixture bot");
      // A finished explicit job must not keep the force flag set and launch another scan.
      if(source.includes('force:!j&&')){
        data.dsqSharedScannerCommandV2={id:"manual-command",key:scope,type:"run",plan:"quick",tasks:["metadata"]};
        await run("runAndroidScannerSlice()");
        assert.equal(data.dsqSharedScannerJobV2.phase,"finished");
        const finished=data.dsqSharedScannerJobV2.id;
        assert.equal(data.dsqAndroidScannerLastScanV1.force,false);
        await run("runAndroidScannerSlice()");
        assert.equal(data.dsqSharedScannerJobV2.id,finished);
        assert.equal(nativeReads,1); // cached native metadata
        // A stale enrollment must not consume a new account's command.
        data.dsqSharedScannerCommandV2={id:"unverified-command",key:scope,type:"run",tasks:["metadata"]};
        nativeId="different-user";
        await run("runAndroidScannerSlice()");
        assert.equal(data.dsqAndroidScannerLastScanV1.command,"manual-command");
        assert.equal(data.dsqSharedScannerJobV2.id,finished);
        nativeId="native-test";
        delete data.dsqSharedScannerCommandV2;
      }
      data.dsqScannerSyncConfigV1=config;data.dsqIdleReadConfigV1={mode:"disabled"};data.dsqSharedScannerJobV2={phase:"paused",key:scope};
    }
  }
  await assert.rejects(run("privateScannerTransport({scope,action:'write'},null)"),/preset does not allow/);
  nativeId="another-user";
  assert.equal((await run("autoScannerRun({explicit:true})")).ok,false);
  assert.equal(writes,0);
  assert.equal(run("privateFyDecision('new','old','old','receive')"),"conflict");
  assert.equal(run("privateFyDecision('old','new','old','receive')"),"download");
  assert.equal(run("privateFyDecision('new','other','old','both')"),"conflict");
  nativeId="native-test";
  for(const role of ["producer","both","local","receiver","off"]){
    ctx.requestedRole=role;
    const r=await run("scannerConfigure({role:requestedRole,scope,interval:30,passphrase:password})");
    assert.equal(r.role,role);
    assert.equal(data.dsqScannerSyncConfigV1.interval,30);
    assert.equal(data.dsqIdleReadConfigV1.mode==="disabled",["off","receiver"].includes(role));
  }
  assert.equal((await run("privateFyAuto({scope,action:'status'},null)")).enabled,false);
  data["dsqPrivateForYouSyncConsentV1:"+scope]=true;
  const fy={version:1,account:scope,profiles:{version:1,selected:"p",profiles:{p:{name:"fixture"}}},reviews:{version:1,records:{}}};
  ctx.fy=fy;
  const packed=await run('scannerEncrypt(scope,fy,{password},"forYou")');
  ctx.packed=packed;
  const restored=await run('scannerDecrypt(scope,packed,{password},"forYou")');
  assert.equal(restored.profiles.profiles.p.name,"fixture");
  await assert.rejects(run('scannerDecrypt(scope,packed,{password},"scanner")'),/key does not match/);
  const fyKey="qolPrivateForYouV1_"+scope;
  cloud[fyKey]={...packed.manifest,version:2};packed.chunks.forEach((c,i)=>cloud[fyKey+"_"+i]=c);
  const received=await run('privateForYouTransport({scope,action:"read"},null)');
  assert.equal(received.value.version,2);
  assert.equal(received.chunks.length,packed.chunks.length);
  await assert.rejects(run('privateForYouTransport({scope,action:"write",expected:null,value:{...packed.manifest,version:2},chunks:packed.chunks},null)'),/changed or is invalid/);
  delete cloud[fyKey+"_0"];
  delete data.dsqPrivateFyCipherCacheV2;
  await assert.rejects(run('privateForYouTransport({scope,action:"read"},null)'),/incomplete private cloud snapshot/);
  if(source.includes("manualPrivatePassphrase")){
    // Explicit conversion and download are independently gated by current native account and consent.
    const scannerKey="qolPrivateScannerV1_"+scope;
    data.dsqScannerSyncConfigV1={...config,role:"both"};
    data.dsqScannerVerifiedSessionV1={key:scope,checkedAt:Date.now()};
    cloud[scannerKey]=encrypted.manifest;encrypted.chunks.forEach((c,i)=>cloud[scannerKey+"_"+i]=c);
    delete data.dsqScannerCloudCacheV1;
    ctx.oldManifest=encrypted.manifest;
    const convert=async(format,expected)=>{ctx.format=format;ctx.expected=expected;return run('privateScannerTransport({scope,action:"convert-format",passphrase:password,expected,format},null)');};
    let before=writes;
    await assert.rejects(run('privateScannerTransport({scope,action:"convert-format",passphrase:"wrong passphrase!",expected:oldManifest,format:"incremental"},null)'));
    assert.equal(writes,before);
    await convert("incremental",encrypted.manifest);assert.equal(cloud[scannerKey].version,2);
    ctx.expected=cloud[scannerKey];
    const decoded=await run('privateScannerTransport({scope,action:"read-decoded",passphrase:password,expected},null)');
    assert.equal(decoded.decoded.favorites.ids[0],snapshot.favorites.ids[0]);
    data.dsqScannerSyncConfigV1={...config,role:"receiver"};
    before=writes;await assert.rejects(convert("legacy",cloud[scannerKey]),/preset does not allow/);assert.equal(writes,before);
    data.dsqScannerSyncConfigV1={...config,role:"both"};
    await assert.rejects(convert("legacy",encrypted.manifest),/changed/);
    await convert("legacy",cloud[scannerKey]);assert.equal(cloud[scannerKey].version,1);
    // For You uses its independent consent; v2 can convert to v3 and back.
    cloud[fyKey]={...packed.manifest,version:2};packed.chunks.forEach((c,i)=>cloud[fyKey+"_"+i]=c);
    delete data.dsqPrivateFyCipherCacheV2;
    ctx.expected=cloud[fyKey];
    await run('privateForYouTransport({scope,action:"convert-format",passphrase:password,expected,format:"incremental"},null)');
    assert.equal(cloud[fyKey].version,3);ctx.expected=cloud[fyKey];
    const f=await run('privateForYouTransport({scope,action:"read-decoded",passphrase:password,expected},null)');
    assert.equal(f.decoded.profiles.profiles.p.name,"fixture");
    data["dsqPrivateForYouSyncConsentV1:"+scope]=false;
    before=writes;await assert.rejects(run('privateForYouTransport({scope,action:"convert-format",passphrase:password,expected,format:"legacy"},null)'),/enable private/);assert.equal(writes,before);
    data["dsqPrivateForYouSyncConsentV1:"+scope]=true;
    await run('privateForYouTransport({scope,action:"convert-format",passphrase:password,expected,format:"legacy"},null)');assert.equal(cloud[fyKey].version,2);
    // A successful cryptographic decode alone is not a local download receipt.
    const cfgKey="dsqPrivateForYouAutoV1:"+scope;
    await assert.rejects(run('privateFyAuto({scope,action:"configure",passphrase:"wrong passphrase!",mode:"receive"},null)'));
    await run('privateFyAuto({scope,action:"configure",passphrase:password,mode:"receive"},null)');
    const digest=await run('privateFyDigest(fy)');ctx.digest=digest;
    data[cfgKey]={...data[cfgKey],pendingDigest:digest};
    await assert.rejects(run('privateFyAuto({scope,action:"ack",digest},null)'));
    assert.equal(data[cfgKey].pendingDigest,digest);
    data["dsqRecommendationPrefsV1:"+scope]=fy.profiles;
    data["dsqPrivateReviewsV1:"+scope]=fy.reviews;
    assert.equal((await run('privateFyAuto({scope,action:"ack",digest},null)')).ok,true);
    assert.equal(data[cfgKey].pendingDigest,null);assert.equal(data[cfgKey].lastDigest,digest);
    if(source.includes("async function privateFyCausalValidate")){
      ctx.expected=cloud[fyKey];
      await run('privateForYouTransport({scope,action:"convert-format",passphrase:password,expected,format:"causal"},null)');
      assert.equal(cloud[fyKey].version,4);
      ctx.expected=cloud[fyKey];
      const verified=await run('privateForYouTransport({scope,action:"read-decoded",passphrase:password,expected},null)');
      assert.equal(verified.decoded.profiles.profiles.p.name,"fixture");
      assert.equal(verified.decoded.causal,undefined);
      before=writes;
      await assert.rejects(run('privateForYouTransport({scope,action:"convert-format",passphrase:password,expected,format:"legacy"},null)'),/downgrade/);
      assert.equal(writes,before);
      let result=await run('privateFyAuto({scope,action:"reconcile",snapshot:fy,force:true},null)');
      assert.equal(result.ok,true);
      assert.ok(data[cfgKey].baseLedger.causal);
      assert.equal(writes,before); // receive mode cannot upload.
      console.log("PASS authenticated For You causal conversion, receiver and downgrade protection");
    }
    console.log("PASS explicit authenticated snapshot conversion both directions, wrong key, stale revision, receiver, consent, and verified local For You receipt");
  }
  if(source.includes("async function syncLibrary")){
    window.__spicyChatQolBundledVersion="0.3.34";
    const local="12345678-1234-1234-1234-123456789abc",id="abcdefab-cdef-abcd-efab-cdefabcdefab";
    const library={format:"dsq-persona-library",version:1,scope,rows:[{local,ids:[],head:id,versions:[{id,at:1700000000000,hash:"a".repeat(64),data:{name:"fixture private Persona",highlights:"fixture"},keep:false}]}]};
    ctx.library=library;
    const pack=await run("scannerEncrypt(scope,library,{password},'personaLibrary')");
    const prefix="qolPrivatePersonaLibraryV1_"+scope;
    cloud[prefix]=pack.manifest;pack.chunks.forEach((c,i)=>cloud[prefix+"_"+i]=c);
    const consent="dsqPersonaConsentV1:"+scope,inbox="dsqPersonaInboxV1:"+scope,key="dsqPersonaLibraryV1:"+scope;
    data.dsqScannerSyncConfigV1=config;
    const before=writes;
    assert.equal(await run("syncLibrary(config,{password},async()=>{})"),"");
    assert.equal(data[inbox],undefined);
    data[consent]={deviceId:"phone",cloudAccount:"cloud",avatars:false};
    await run("syncLibrary(config,{password},async()=>{})");
    assert.equal(data[inbox].rows[0].versions[0].data.name,"fixture private Persona");
    assert.equal(writes,before);
    data.dsqScannerSyncConfigV1={...config,role:"producer"};
    data[key]={...library,rows:[{...library.rows[0],local:"12345678-1234-1234-1234-123456789abd"}]};
    await run("syncLibrary({...config,role:'producer'},{password},async()=>{})");
    assert.equal(writes,before+1);
    assert(!JSON.stringify(cloud).includes("fixture private Persona"));
    delete data[consent];
    assert.equal(await run("syncLibrary({...config,role:'producer'},{password},async()=>{})"),"");
    assert.equal(writes,before+1);
    console.log("PASS private Persona library consent, encrypted upload and receive-only import");
  }
  console.log("PASS "+file+" private encryption, chunk transport, consent, receiver, account mismatch, conflict");
}
async function testReadOnlyQuarantineAudit(){
  for(const file of ["../assets/js/bridge.js","../assets/options/options-bridge.js"]){
    const source=fs.readFileSync(path.join(__dirname,file),"utf8");
    if(!source.includes("remoteOnlyTombstones"))continue;
    const a=source.indexOf("  async function inspectCloudStorageAndroid()"),b=source.indexOf("  const SCANNER_SYNC_CONFIG",a);
    assert(a>=0&&b>a);
    const ids=Array.from({length:5000},(_,i)=>"12345678-1234-1234-1234-"+i.toString(16).padStart(12,"0"));
    const list={ids,names:[]}, cloud={["qolDataV1_blockedBots_"+"a".repeat(32)+"_00"]:{entries:ids.map((id,i)=>[id,2,i<4821?0:1])}};
    const local={blockedBots:list,"dsSettingV1:blockedBotIds":ids,"dsSettingV1:blockedBotNames":[],qolSyncListLedgerV1:{local:{blockedBots:{[ids[0]]:[1,0]}},dirty:{blockedBots:[]},lastIds:{blockedBots:ids}}};
    const state={accountId:"account",deviceId:"device"},auth={token:"fixture"};
    const ctx=vm.createContext({TextEncoder,Date,console,getStateAndAuth:async()=>({state,auth}),
      api:async()=>({changes:cloud,revision:4,hasMore:false}),storageGet:async()=>local,
      DEVICE_PREFS_KEY:"qolSyncDevicePrefsV1",LIST_LEDGER_KEY:"qolSyncListLedgerV1",REVISION_KEY:"revision",GRANULAR_PREFIX:"dsSettingV1:",
      validJournalOp:op=>Array.isArray(op)&&[0,1].includes(op[1]),listShard:()=>0,
      chooseListOp:(a,b)=>!a||b[0]>a[0]?b:a,listIds:value=>value?.ids||[],
      scopeQuarantines:new Map(),requireSafeRemovalBatch:(_scope,_before,removed)=>{if(removed>100)throw Error("quarantined");},safeErrorMessage:e=>e.message});
    const result=await vm.runInContext(source.slice(a,b)+"\ninspectCloudStorageAndroid()",ctx);
    assert.equal(result.ok,true,result.message);const row=result.lists.blockedBots;
    assert.equal(row.proposedRemovals,4821);assert.equal(row.remoteOnlyTombstones,4820);assert.equal(row.bothTombstones,1);
    assert.equal(row.mirrorOnly,0);assert.equal(row.quarantine,"quarantined");
  }
  console.log("PASS read-only 4821-removal provenance audit; quarantine retained");
}
async function testExportAdapter(){
  const dart=fs.readFileSync(path.join(__dirname,"../lib/services/js_bundle_service.dart"),"utf8");
  const source=fs.readFileSync(process.argv[2]||path.join(__dirname,"../assets/js/chat-export.js"),"utf8");
  let adapted=source;
  const block=dart.slice(dart.indexOf("if(blob=='276b31ae"),dart.indexOf("if (file.endsWith('/options-account-sync.js'))"));
  const pairs=[...block.matchAll(/\(r'''([\s\S]*?)''',\s*r'''([\s\S]*?)'''\)/g)];
  assert(pairs.length>=8);
  for(const [,old,replacement] of pairs){
    let a=old,b=replacement;
    if(source.includes('boundedLocal=false')&&old.includes('async function loadAllMessagesViaApiLegacy')){
      a=a.replace('onProgress = null','onProgress = null, boundedLocal=false');
      b=b.replace('onProgress = null','onProgress = null, boundedLocal=false');
    }else if(source.includes('loadLegacyExportWithRecovery')&&old.includes('return loadAllMessagesViaApiLegacy({settings,lock,onProgress})')){
      a=a.replace('loadAllMessagesViaApiLegacy','loadLegacyExportWithRecovery');
      b=b.replace('loadAllMessagesViaApiLegacy','loadLegacyExportWithRecovery');
    }
    assert.equal(adapted.split(a).length,2);adapted=adapted.replace(a,()=>b);
  }
  new vm.Script(adapted);
  if(adapted.includes("DS_ANDROID_CHAT_EXPORT_CAPTURE"))await testExportCapture(adapted);

  const segment=pairs[0][2].split("}else if(opts.fileHandle)")[0]+"}\nreturn writer;";
  const factory=new Function("DS","disk","chatRouteIds","exportRouteKey","exportRouteEpoch","hasExactExportConversation","exportDataCurrent","data","exportSameChat","chrome","filename","spec","opts","btoa","let writer;return (async()=>{"+segment+"})()");
  const calls=[];let route="/chat/a/c",total=0;
  const chrome={runtime:{sendMessage:async m=>{calls.push(m);if(m.action==="open")return {ok:true,id:"stream"};if(m.action==="write"){assert.equal(m.offset,total);const n=Buffer.from(m.base64,"base64").length;assert(n<=65536);total+=n;return {ok:true,bytes:total};}return {ok:true};}}};
  const writer=await factory({isNativeAndroidStorage:()=>true,canStartForegroundWork:()=>true},false,()=>({characterId:"a",conversationId:"c"}),()=>route,()=>1,()=>true,()=>true,{},()=>true,chrome,"test.txt",{mime:"text/plain"},{},btoa);
  await writer.write(new Uint8Array(131073));
  assert.equal(total,131073);
  assert.equal(calls.filter(c=>c.action==="write").length,3);
  await writer.close();
  assert.equal(calls.at(-1).offset,131073);
  route="/chat/a/clone";
  await assert.rejects(writer.close(),/Conversation changed/);
  console.log("PASS exact upstream export source adapter, chunk bounds, offsets and conversation guard");
}
async function testExportCapture(source){
  // Execute the actual adapted legacy exporter using synthetic API pages and
  // an in-memory native journal. This is not a physical renderer-kill test.
  const begin=source.indexOf("  async function loadAllMessagesViaApiLegacy(");
  const end=source.indexOf("  const EXPORT_DISK_THRESHOLD",begin);
  const prefixStart=source.indexOf("  function recoveryRepairPrefix("),prefixEnd=source.indexOf("  function recoveryLinkedPath(",prefixStart);
  assert(begin>=0&&end>begin&&prefixStart>=0&&prefixEnd>prefixStart);
  const saved=new Map(),calls=[];let fail=true,route="chat-one",account="a".repeat(64),changeOnRead=false;
  const row=(id,prev)=>({id,prev_id:prev,role:"user",content:"fixture "+id,unneededPrivateField:"do not persist"});
  const pages={"":{messages:[row("a","b"),row("b","c")],num_messages:4},"b":{messages:[row("c","d")],num_messages:4},"c":{messages:[row("d","")],num_messages:4}};
  const ctx=vm.createContext({crypto,TextEncoder,performance,console,confirm:()=>true,
    DS:{state:{},fetchChatHistoryPage:()=>{},sleep:async()=>{}},
    chatRouteIds:()=>({characterId:"bot",conversationId:route}),hasExactExportConversation:()=>true,
    exportRouteKey:()=>route,exportRouteEpoch:()=>0,exportAccountScope:async()=>account,
    isAndroidExportHost:()=>true,collectBotInfo:()=>({}),collectExportImageLinks:()=>[],
    apiHistoryMessages:d=>d.messages.map(r=>({id:r.id,text:r.content})),
    explicitApiParent:r=>r.prev_id,apiRowStartsConversation:r=>r?.prev_id==="",
    fetchApiHistoryPageWithRetry:async(_bot,_chat,{lastId})=>{calls.push(lastId);if(lastId==="c"&&fail)throw Error("interrupted");return {data:pages[lastId]};},
    retryAnomalousHistoryPage:async(data,_cursor,limit)=>({data,limit}),
    exportEta:()=>({}),exportHistoryFailureKind:()=>"interrupted",mountedExportEvidence:()=>({}),exportMountedConflict:()=>false,
    checkpointExportVerification:e=>({complete:e.reason==="api-chain-start",completeness:e.reason}),
    touchExportActivity:()=>{},chrome:{runtime:{sendMessage:async m=>{
      const key=m.scope+":"+m.conversationId+":"+m.head;
      const list=saved.get(key)||[];
      if(m.action==="open")return {ok:true,count:list.length};
      if(m.action==="append"){assert.equal(m.index,list.length);list.push({data:m.data,cursor:m.cursor});saved.set(key,list);return {ok:true,index:m.index};}
      if(m.action==="read"){if(changeOnRead)account="c".repeat(64);return {ok:true,...list[m.index]};}
      throw Error("Unexpected action");
    }}}});
  vm.runInContext(source.slice(prefixStart,prefixEnd)+source.slice(begin,end),ctx);
  const run=()=>vm.runInContext("loadAllMessagesViaApiLegacy({settings:{},lock:{}})",ctx);
  const interrupted=await run();assert.equal(interrupted.complete,false);assert.equal(interrupted.androidCapturePages,2);
  assert.equal([...saved.values()][0].some(p=>p.data.includes("unneededPrivateField")),false);
  fail=false;calls.length=0;
  const resumed=await run();assert.equal(resumed.complete,true);assert.equal(resumed.androidRestoredPages,1);assert.deepEqual(calls,["","c"]);
  route="clone";calls.length=0;
  assert.equal((await run()).androidRestoredPages,0);assert.deepEqual(calls,["","b","c"]);
  route="chat-one";changeOnRead=true;
  await assert.rejects(run(),/Native account changed/);
  console.log("PASS legacy Android export interruption, same-head resume, clone isolation, account change, minimal projection");
}
async function testNativeAccountRelay(){
  const dart=fs.readFileSync(path.join(__dirname,"../lib/screens/webview_screen.dart"),"utf8");
  // The prior candidate's pre-sync run has no direct account relay yet.
  if(!dart.includes("DSQ_ANDROID_VERIFY_ACCOUNT"))return;
  const start=dart.indexOf('const valid=()=>window.__spicyChatQolAndroidDocumentToken===expectedToken');
  const end=dart.indexOf('"""',start);
  assert(start>=0&&end>start);
  const relay=new Function("window","document","navigator","crypto","CustomEvent","request","expectedToken","setTimeout","clearTimeout","return (async()=>{"+dart.slice(start,end)+"})()");
  const win=new EventTarget();win.__spicyChatQolAndroidDocumentToken="doc";
  class CE extends Event{constructor(name,opts){super(name);this.detail=opts.detail;}}
  const doc={documentElement:{getAttribute:()=> "1"}};
  let nativeReads=0, cacheReads=0, invalidate=false, busy=false;
  win.addEventListener("ds-qol-your-stats-request-v1",e=>{
    const d=JSON.parse(e.detail);
    if(d.action==="account")nativeReads++;else if(d.action==="cachedAccount")cacheReads++;else assert.fail("unexpected action");
    if(invalidate)win.__spicyChatQolAndroidDocumentToken="other";
    win.dispatchEvent(new CE("ds-qol-your-stats-response-v1",{detail:JSON.stringify({requestId:d.requestId,ok:true,id:"native-test",username:"Native"})}));
  });
  const call=type=>relay(win,doc,{locks:{request:async(_n,_o,cb)=>cb(busy?null:{})}},crypto,CE,{type},"doc",setTimeout,clearTimeout);
  assert.equal((await call("DSQ_ANDROID_VERIFY_ACCOUNT")).id,"native-test");
  assert.equal(await call("DSQ_ANDROID_PRIVATE_SCOPE"),"native-test");
  assert.equal(nativeReads,1);assert.equal(cacheReads,1);
  busy=true;assert.equal((await call("DSQ_ANDROID_VERIFY_ACCOUNT")).ok,false);assert.equal(nativeReads,1);
  busy=false;invalidate=true;assert.equal(await call("DSQ_ANDROID_VERIFY_ACCOUNT"),null);
  assert.equal(await call("DSQ_ANDROID_PRIVATE_SCOPE"),null);
  console.log("PASS native account relay without desktop Your Stats, cache-only scope, research lock and document invalidation");
}

async function testDurableSharedHistory(){
  const file=path.join(__dirname,"../assets/native/shared-your-stats-scan.js");
  if(!fs.existsSync(file))return;
  globalThis.crypto ||= crypto;
  const scanner=require(file),storage=require("../assets/native/shared-your-stats-storage.js");
  const uid=i=>"abcdabcd-abcd-abcd-abcd-"+String(i).padStart(12,"0");
  const bot=uid(200),conversation=uid(201);
  let header=null,pages=[],saved=null,blocked=true,restored=0;
  const store={get:async()=>saved?{complete:saved}:null,checkpointHeader:async()=>header,
    checkpointLoad:async()=>({header,pages}),checkpointAppend:async(_lane,h,rows)=>{header=structuredClone(h);pages.push({rows:structuredClone(rows),cursor:h.cursor,terminal:h.terminal});},
    checkpointClear:async()=>{header=null;pages=[];},putBatch:async rows=>{saved=storage.cleanSnapshot(rows[0]);return [{status:"stored"}];}};
  const state=scanner.initial();state.targeted=true;state.seeds=[{id:conversation,character_id:bot,num_messages:101}];
  const rows=Array.from({length:101},(_,i)=>({id:uid(i+1),conversation_id:conversation,prev_id:i===100?null:uid(i+2),createdAt:new Date(1700000000000-i*1000).toISOString(),role:i%2?"user":"bot",content:"PRIVATE FIXTURE BODY NEVER PERSISTED"}));
  const read=async(action,args)=>{assert.equal(action,"history");assert.equal(args.conversationId,conversation);if(!args.cursor)return {ok:true,rows:rows.slice(0,100),expected:101};assert.equal(args.cursor,uid(100));if(blocked)throw Error("simulated process interruption");return {ok:true,rows:rows.slice(100),expected:101};};
  const run=(state)=>scanner.scan({state,read,store,storage,checkpointLane:"fixture",resume:{},checkpoint:async()=>{},pageProgress:p=>{if(p.restored)restored+=p.pages;}});
  await assert.rejects(run(state),/simulated process interruption/);
  assert.equal(header.records,100);
  assert(!JSON.stringify(pages).includes("PRIVATE FIXTURE BODY"));
  blocked=false;const restart=structuredClone(state);
  await run(restart);
  assert.equal(restored,1);assert.equal(restart.finished,true);assert.equal(saved.totals.records,101);assert.equal(saved.complete,true);assert.equal(header,null);
  assert(!JSON.stringify(saved).includes("PRIVATE FIXTURE BODY"));
  console.log("PASS shared native history durable-page interruption and restart; raw text not persisted");
}


async function testMobileDensity(){
  const source=fs.readFileSync(path.join(__dirname,"../assets/js/card-workflow.js"),"utf8").replace(/\r\n/g,"\n");
  const dart=fs.readFileSync(path.join(__dirname,"../lib/services/js_bundle_service.dart"),"utf8");
  const start=dart.indexOf("if (file.endsWith('/card-workflow.js'))"),end=dart.indexOf("if (file.endsWith('/chat-export.js'))",start);
  const block=dart.slice(start,end);
  const parts=[...block.matchAll(/r'''([\s\S]*?)'''/g)].map(m=>m[1]);
  assert.equal(parts.length,4);
  const density=source.slice(source.indexOf("  function applyDensity("),source.indexOf("  function closeModal("));
  const script=parts[0]+JSON.stringify(parts[1])+parts[2]+density+parts[3];
  const root={dataset:{},append(){},removeAttribute(k){if(k==="data-ds-card-density")delete this.dataset.dsCardDensity;}};
  const doc={documentElement:root,createElement:()=>({})};
  const classes=()=>{const x=new Set();return {contains:k=>x.has(k),add:k=>x.add(k)};};
  const image={classList:classes()},card={classList:classes(),querySelector:()=>image};
  const win={DragonScriptQoL:{state:{settings:{enabled:true,cardDensityMode:"normal"},domRevision:1}}},DS=win.DragonScriptQoL;
  let scans=0;DS.collectCards=()=>{scans++;return [{card}];};
  const loc={href:"https://spicychat.ai/"};
  require("node:vm").runInNewContext(script,{window:win,document:doc,location:loc});
  await DS.applyCardWorkflow();assert.equal(scans,0);
  DS.state.settings.cardDensityMode="compact";await DS.applyCardWorkflow();assert.equal(root.dataset.dsCardDensity,"compact");assert.equal(scans,1);
  assert(card.classList.contains("ds-card-density-target"));assert(image.classList.contains("ds-card-density-image"));
  await DS.applyCardWorkflow();assert.equal(scans,1);
  DS.state.settings.cardDensityMode="dense";await DS.applyCardWorkflow();assert.equal(root.dataset.dsCardDensity,"dense");
  DS.state.settings.cardDensityMode="normal";await DS.applyCardWorkflow();assert.equal(root.dataset.dsCardDensity,undefined);
  console.log("PASS mobile density uses shared card layout, native default, no repeat scan in unchanged revision");
}

(async()=>{for(const file of ["../assets/js/bridge.js","../assets/options/options-bridge.js"])await test(path.join(__dirname,file));await testReadOnlyQuarantineAudit();await testExportAdapter();await testNativeAccountRelay();await testDurableSharedHistory();await testMobileDensity();})().catch(e=>{console.error(e);process.exitCode=1;});

// Run the v0.3.37 authoritative-list and receipt contract in the engine gate.
require("node:child_process").execFileSync(process.execPath,[path.join(__dirname,"android_sync_receipt_fixtures.js"),path.join(__dirname,"../assets/js/bridge.js"),path.join(__dirname,"../assets/options/options-bridge.js")],{stdio:"inherit"});

require("node:child_process").execFileSync(process.execPath,[path.join(__dirname,"android_sync_scheduler_fixtures.js")],{stdio:"inherit"});
