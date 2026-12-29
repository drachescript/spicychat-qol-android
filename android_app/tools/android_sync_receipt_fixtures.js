"use strict";
const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert/strict");
async function run(file){
 const src=fs.readFileSync(file,"utf8").replace(/\r\n/g,"\n"),slice=(a,b)=>src.slice(src.indexOf(a),src.indexOf(b,src.indexOf(a)+1));
 const id="abcdefab-cdef-abcd-efab-cdefabcdefab",id2="bbcdefab-cdef-abcd-efab-cdefabcdefab";
 const clone=x=>JSON.parse(JSON.stringify(x));let values={blockedBots:{ids:[id],names:[],meta:{}}, "s:blockedBotIds":[id],"s:blockedBotNames":[],index:["blockedBotIds","blockedBotNames"]};
 let commits=0,fail=false,dropLedger=false,quarantined=false,networkConfirmed=true,receiptState={},ctxIdentity={state:{accountId:"a",deviceId:"d"},auth:{token:"t"},prefs:{listModes:{blockedBots:"off"}}};
 const c=vm.createContext({window:{__spicyChatQolBundledVersion:"0.3.37"},GRANULAR_PREFIX:"s:",INDEX_KEY:"index",LIST_LEDGER_KEY:"ledger",STATE_KEY:"state",LIST_NAMES:["blockedBots","laterBots"],LIST_SOURCES:{blockedBots:{storage:"blockedBots"},laterBots:{storage:"laterBots"}},activeSyncReceipt:null,LIST_SHARDS:32,expectedListWrites:new Map(),pendingListSources:new Set(),listSyncTimer:null,clearTimeout:()=>{},armAndroidListUpload:async()=>{},listMayUpload:()=>true,parseListDataKey:()=>null,
   syncForeground:()=>true,storageGet:async keys=>Object.fromEntries(keys.filter(k=>Object.hasOwn(values,k)).map(k=>[k,clone(values[k])])),getSyncContext:async()=>ctxIdentity,
   retryCloudConflict:async f=>f(),compareCloudStorage:async(expected,payload)=>{if(fail)throw Error("write not durable");for(const [k,v] of Object.entries(expected))assert.deepEqual(clone(values[k]??null),clone(v));Object.assign(values,clone(payload));if(dropLedger)delete values.ledger;commits++;},
   randomUuid:()=>require("node:crypto").randomUUID(),androidListDelay:()=>2,
   equalValue:(a,b)=>JSON.stringify(a)===JSON.stringify(b),now:()=>1234,saveStatePatch:async p=>{Object.assign(receiptState,clone(p));values.state=receiptState;},
   recordFailure:async e=>({ok:false,message:e.message}),syncNowCore:async()=>{c.activeSyncReceipt.networkConfirmed=networkConfirmed;return {ok:true,quarantined:quarantined?{blockedBots:"quarantined"}:{}};}
 });
 vm.runInContext(slice("  function listShard(","  function listDataKey(")+slice("  function listIds(","  const cloudLedgerBaselines")+slice("  function hasCausalBlockedJournal(","  function reconcileListJournal(")+slice("  async function mutateAndroidBlockedRecords(","  async function handleAndroidSyncMessage")+slice("  async function syncNowInternal(","  async function syncNowCore"),c);
 assert.equal(vm.runInContext('needsCausalBlockedBridge({local:{blockedBots:{a:[1,1,{rev:"x"}]}}})',c),true);
 // A legacy tombstone never beats an observed causal block, even with a newer clock.
 const rev="11111111-1111-4111-8111-111111111111", concurrent="22222222-2222-4222-8222-222222222222";
 c.ledger={local:{blockedBots:{[id]:[10,1,{kind:"block",rev}]}},cloud:{},blockSeen:{[id]:[rev]}};
 assert.equal(vm.runInContext('bestListOperations(ledger,"blockedBots")',c)[id][1],1);
 c.ledger.local.blockedBots[id]=[20,0,{kind:"user-unblock",parents:[rev]}];
 assert.equal(vm.runInContext('bestListOperations(ledger,"blockedBots")',c)[id][1],0);
 c.ledger.blockSeen[id].push(concurrent);
 // An unobserved concurrent add prevents accepting the tombstone; the merge retains membership.
 assert.equal(vm.runInContext('observedBlockParents(ledger,Object.keys(ledger.blockSeen)[0],[]).length',c),2);
 c.ledger.local.blockedBots[id]=[30,0];
 assert.equal(vm.runInContext('causalBlockedPatch(ledger,0,[[Object.keys(ledger.local.blockedBots)[0],30,0]]).entries.length',c),0);
 c.window.__spicyChatQolBundledVersion="0.3.37";
 c.msg={type:"DS_BLOCKED_BOT_ADD_RECORDS",ids:[id2],names:[],meta:{}};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);assert.deepEqual(values.blockedBots.ids,[id,id2]);assert.deepEqual(values["s:blockedBotIds"],[id,id2]);
 c.msg={type:"DS_BLOCKED_BOT_REMOVE_RECORDS",ids:[id],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);assert.deepEqual(values.blockedBots.ids,[id2]);assert.deepEqual(values["s:blockedBotIds"],[id2]);
 fail=true;await assert.rejects(vm.runInContext("mutateAndroidBlockedRecords(msg)",c),/not durable/);assert.equal(commits,2);
 fail=false;
 const result=await vm.runInContext("syncNowInternal({explicit:true})",c);assert.equal(result.receipt.verified,true);assert.equal(receiptState.lastReceipt.localTotals.blockedBots,1);
 quarantined=true;const partial=await vm.runInContext("syncNowInternal({explicit:true})",c);assert.equal(partial.ok,false);assert.equal(partial.partial,true);assert.equal(partial.receipt,undefined);
 assert.equal(partial.partialReceipt.completed,false);assert.deepEqual(clone(receiptState.lastPartialReceipt.quarantined),["blockedBots"]);assert.deepEqual(receiptState.lastReceipt,clone(result.receipt));
 networkConfirmed=false;const unconfirmed=await vm.runInContext("syncNowInternal({explicit:true})",c);assert.equal(unconfirmed.ok,false);assert.equal(unconfirmed.partialReceipt,undefined);networkConfirmed=true;
 // A divergent historical baseline must survive explicit local edits.
 const missing="cccdefab-cdef-abcd-efab-cdefabcdefab", fresh="ddcdefab-cdef-abcd-efab-cdefabcdefab";
 ctxIdentity.prefs.listModes.blockedBots="two-way";
 values.ledger={version:1,local:{blockedBots:{[missing]:[10,1],[id2]:[20,1]}},cloud:{},lastIds:{blockedBots:[missing,id2].sort()},dirty:{blockedBots:[]}};
 c.msg={type:"DS_BLOCKED_BOT_ADD_RECORDS",ids:[fresh],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);
 assert.deepEqual(values.ledger.lastIds.blockedBots,[id2,missing,fresh].sort());
 assert.deepEqual(values.ledger.local.blockedBots[missing],[10,1]);
 c.msg={type:"DS_BLOCKED_BOT_REMOVE_RECORDS",ids:[id2],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);
 assert.deepEqual(values.ledger.local.blockedBots[id2],[1234,0]);
 assert.deepEqual(values.ledger.lastIds.blockedBots,[missing,fresh].sort());
 // A native storage change must not turn the older missing member into a tombstone.
 vm.runInContext("const cloudLedgerBaselines=new WeakMap();"+slice("  async function readListLedger()","  function canAutoDownload(")+slice("  async function recordLocalListChange(","  function exceptionRuleHash("),c);
 c.eventNew=clone(values.blockedBots);c.eventOld={ids:[id2,fresh],names:[],meta:{}};
 const beforeEvent=clone(values.ledger);
 await assert.rejects(vm.runInContext('recordLocalListChange("blockedBots",eventNew,eventOld)',c),/prior list differs/);
 assert.deepEqual(values.ledger,beforeEvent);
 // Causal explicit add/unblock: journal and membership commit together.
 c.window.__spicyChatQolBundledVersion="0.3.38";
 c.msg={type:"DS_BLOCKED_BOT_ADD_RECORDS",ids:[fresh],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);
 const added=clone(values.ledger.local.blockedBots[fresh]);
 assert.equal(added[2].kind,"block");
 c.msg={type:"DS_BLOCKED_BOT_REMOVE_RECORDS",ids:[fresh],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);
 assert.equal(values.ledger.local.blockedBots[fresh][2].kind,"user-unblock");
 assert(values.ledger.local.blockedBots[fresh][2].parents.includes(added[2].rev));
 assert(values.ledger.blockSeen[fresh].includes(added[2].rev));
 const saved=clone(values.ledger);
 dropLedger=true;
 c.msg={type:"DS_BLOCKED_BOT_ADD_RECORDS",ids:[id],names:[]};
 await assert.rejects(vm.runInContext("mutateAndroidBlockedRecords(msg)",c),/not confirmed/);
 values.ledger=saved;dropLedger=false;
 if(file.includes("options-bridge")){
   vm.runInContext(slice("  async function blockedReviewRows()","  async function mutateAndroidBlockedRecords("),c);
   c.window={confirm:()=>true};
   const rows=await vm.runInContext('reviewBlockedRecords({offset:0})',c);
   assert(rows.rows.some(row=>row.id===missing&&row.reason.includes("missing locally")));
   c.review={members:[missing]};
   assert.equal((await vm.runInContext("confirmReviewedBlocks(review)",c)).ok,true);
   assert(values.blockedBots.ids.includes(missing));assert.equal(values.ledger.local.blockedBots[missing][1],1);

   const responses=[];let calls=0;
   const probeContext=vm.createContext({window:{__spicyChatQolBundledVersion:"0.3.37"},
     sendAndroidMainTabMessage:async()=>{calls++;return responses.shift();},
     normalizePageDiagnostics:v=>v,androidDiagnosticFailure:()=>"unavailable"});
   vm.runInContext(slice("  async function queryAndroidPageDiagnosticsWithRetry()","  function partialAndroidPageDiagnostics"),probeContext);
   responses.push(null);
   assert.equal((await vm.runInContext("queryAndroidPageDiagnosticsWithRetry()",probeContext)).fullAttempted,false);
   assert.equal(calls,1);
   responses.push({ok:true,sampleKind:"lightweight-no-dom",runtimeReady:false});
   assert.equal((await vm.runInContext("queryAndroidPageDiagnosticsWithRetry()",probeContext)).fullAttempted,false);
   assert.equal(calls,2);
   responses.push({ok:true,sampleKind:"lightweight-no-dom",runtimeReady:true},{ok:true});
   const full=await vm.runInContext("queryAndroidPageDiagnosticsWithRetry()",probeContext);
   assert.equal(full.fullAttempted,true);assert.equal(full.full.ok,true);assert.equal(calls,4);
 }
 let apiCalls=0,foreground=true;
 const retry=vm.createContext({syncForeground:()=>foreground,setTimeout:fn=>fn(),apiOnce:async()=>{if(++apiCalls===1)throw Object.assign(Error("transport"),{code:"cloud_read_transport"});return {ok:true};}});
 vm.runInContext(slice("  async function api(path, options = {})","  async function apiOnce("),retry);
 assert.equal((await vm.runInContext('api("/v1/sync?since=0")',retry)).ok,true);assert.equal(apiCalls,2);
 apiCalls=0;await assert.rejects(vm.runInContext('api("/v1/sync",{method:"POST"})',retry),/transport/);assert.equal(apiCalls,1);
 apiCalls=0;foreground=false;await assert.rejects(vm.runInContext('api("/v1/sync?since=0")',retry),/transport/);assert.equal(apiCalls,1);
 console.log("PASS v0.3.37 explicit block mutations, failed write and local-only receipt/quarantine: "+file);
}
(async()=>{for(const path of process.argv.slice(2))await run(path)})().catch(e=>{console.error(e);process.exitCode=1;});
