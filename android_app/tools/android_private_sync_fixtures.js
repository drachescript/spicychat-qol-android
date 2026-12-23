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
  let nativeReads=0;
  const window={__spicyChatQolBundledVersion:"0.3.33",DragonScriptQoL:{readPersonaHistoryAccount:async()=>nativeId,readAndroidScanner:async()=>{nativeReads++;throw Error("Unexpected native read");}},flutter_inappwebview:{callHandler:async(_name,request)=>{
    const r=JSON.parse(request);
    if(r.action==="get")return {ok:true,present:true};
    if(r.action==="decrypt"||r.action==="encrypt"){
      const k=await crypto.subtle.deriveKey({name:"PBKDF2",salt:Buffer.from(r.salt,"base64"),iterations:600000,hash:"SHA-256"},await crypto.subtle.importKey("raw",new TextEncoder().encode(password),"PBKDF2",false,["deriveKey"]),{name:"AES-GCM",length:256},false,["encrypt","decrypt"]);
      const value=await crypto.subtle[r.action]({name:"AES-GCM",iv:Buffer.from(r.iv,"base64"),additionalData:Buffer.from(r.aad,"base64")},k,Buffer.from(r.data,"base64"));
      return {ok:true,data:Buffer.from(value).toString("base64")};
    }
    return {ok:true};
  }}};window.top=window;
  const ctx=vm.createContext({window,crypto,TextEncoder,TextDecoder,Blob,CompressionStream,DecompressionStream,btoa,atob,Uint8Array,Date,console,
    storageGet:async keys=>Object.fromEntries(keys.filter(k=>Object.hasOwn(data,k)).map(k=>[k,data[k]])),
    storageSet:async values=>{Object.assign(data,values);return true;},storageRemove:async keys=>{keys.forEach(k=>delete data[k]);return true;},
    getSyncContext:async()=>({state,auth}),getCloudBackoff:async()=>({}),syncForeground:()=>true,IS_ANDROID_OPTIONS:false,
    equalValue:(a,b)=>JSON.stringify(a)===JSON.stringify(b),safeErrorMessage:e=>e.message,now:()=>Date.now(),
    api:async(_url,options)=>{if(options.method==="POST"){writes++;Object.assign(cloud,options.body.changes);return {revision:2};}return {revision:1,changes:cloud,deletedKeys:[],hasMore:false};},
    document:{activeElement:null},scope,password,config,data,
    chrome:{storage:{local:{get:async keys=>Object.fromEntries(keys.map(k=>[k,data[k]]))}}}});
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
  const prefix="qolPrivateScannerV1_"+scope;cloud[prefix]=encrypted.manifest;encrypted.chunks.forEach((c,i)=>cloud[prefix+"_"+i]=c);
  assert.equal((await run("autoScannerRun({explicit:true})")).downloaded,true);
  assert.equal(data["dsqScannerImportedV1:"+scope].favorites.ids[0],snapshot.favorites.ids[0]);
  assert.equal(data.dsqSharedScannerJobV2.phase,"paused");
  assert.equal(writes,0);
  if(source.includes("async function runAndroidScannerSlice")){
    await run("runAndroidScannerSlice()");
    assert.equal(nativeReads,0);
    assert.equal(data.dsqSharedScannerJobV2.phase,"paused");
    data.dsqScannerSyncConfigV1={...config,role:"off"};
    await run("runAndroidScannerSlice()");
    assert.equal(nativeReads,0);
    data.dsqScannerSyncConfigV1=config;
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
  console.log("PASS "+file+" private encryption, chunk transport, consent, receiver, account mismatch, conflict");
}
async function testExportAdapter(){
  const dart=fs.readFileSync(path.join(__dirname,"../lib/services/js_bundle_service.dart"),"utf8");
  const source=fs.readFileSync(process.argv[2]||path.join(__dirname,"../assets/js/chat-export.js"),"utf8");
  let adapted=source;
  const block=dart.slice(dart.indexOf("if(blob=='bd3f3905"),dart.indexOf("if (file.endsWith('/options-account-sync.js'))"));
  const pairs=[...block.matchAll(/\(r'''([\s\S]*?)''',\s*r'''([\s\S]*?)'''\)/g)];
  assert(pairs.length>=8);
  for(const [,old,replacement] of pairs){assert.equal(adapted.split(old).length,2);adapted=adapted.replace(old,()=>replacement);}
  new vm.Script(adapted);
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
(async()=>{for(const file of ["../assets/js/bridge.js","../assets/options/options-bridge.js"])await test(path.join(__dirname,file));await testExportAdapter();await testNativeAccountRelay();})().catch(e=>{console.error(e);process.exitCode=1;});
