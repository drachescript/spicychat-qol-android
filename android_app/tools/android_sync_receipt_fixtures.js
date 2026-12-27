"use strict";
const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert/strict");
async function run(file){
 const src=fs.readFileSync(file,"utf8").replace(/\r\n/g,"\n"),slice=(a,b)=>src.slice(src.indexOf(a),src.indexOf(b,src.indexOf(a)+1));
 const id="abcdefab-cdef-abcd-efab-cdefabcdefab",id2="bbcdefab-cdef-abcd-efab-cdefabcdefab";
 const clone=x=>JSON.parse(JSON.stringify(x));let values={blockedBots:{ids:[id],names:[],meta:{}}, "s:blockedBotIds":[id],"s:blockedBotNames":[],index:["blockedBotIds","blockedBotNames"]};
 let commits=0,fail=false,quarantined=false,receiptState={},ctxIdentity={state:{accountId:"a",deviceId:"d"},auth:{token:"t"},prefs:{listModes:{blockedBots:"off"}}};
 const c=vm.createContext({GRANULAR_PREFIX:"s:",INDEX_KEY:"index",LIST_LEDGER_KEY:"ledger",STATE_KEY:"state",LIST_NAMES:["blockedBots","laterBots"],LIST_SOURCES:{blockedBots:{storage:"blockedBots"},laterBots:{storage:"laterBots"}},activeSyncReceipt:null,
   syncForeground:()=>true,storageGet:async keys=>Object.fromEntries(keys.filter(k=>Object.hasOwn(values,k)).map(k=>[k,clone(values[k])])),getSyncContext:async()=>ctxIdentity,
   retryCloudConflict:async f=>f(),compareCloudStorage:async(expected,payload)=>{if(fail)throw Error("write not durable");for(const [k,v] of Object.entries(expected))assert.deepEqual(clone(values[k]??null),clone(v));Object.assign(values,clone(payload));commits++;},
   equalValue:(a,b)=>JSON.stringify(a)===JSON.stringify(b),now:()=>1234,saveStatePatch:async p=>{Object.assign(receiptState,clone(p));values.state=receiptState;},
   recordFailure:async e=>({ok:false,message:e.message}),syncNowCore:async()=>{c.activeSyncReceipt.networkConfirmed=true;return {ok:true,quarantined:quarantined?{blockedBots:"quarantined"}:{}};}
 });
 vm.runInContext(slice("  function listIds(","  const cloudLedgerBaselines")+slice("  async function mutateAndroidBlockedRecords(","  async function handleAndroidSyncMessage")+slice("  async function syncNowInternal(","  async function syncNowCore"),c);
 c.msg={type:"DS_BLOCKED_BOT_ADD_RECORDS",ids:[id2],names:[],meta:{}};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);assert.deepEqual(values.blockedBots.ids,[id,id2]);assert.deepEqual(values["s:blockedBotIds"],[id,id2]);
 c.msg={type:"DS_BLOCKED_BOT_REMOVE_RECORDS",ids:[id],names:[]};
 assert.equal((await vm.runInContext("mutateAndroidBlockedRecords(msg)",c)).ok,true);assert.deepEqual(values.blockedBots.ids,[id2]);assert.deepEqual(values["s:blockedBotIds"],[id2]);
 fail=true;await assert.rejects(vm.runInContext("mutateAndroidBlockedRecords(msg)",c),/not durable/);assert.equal(commits,2);
 fail=false;
 const result=await vm.runInContext("syncNowInternal({explicit:true})",c);assert.equal(result.receipt.verified,true);assert.equal(receiptState.lastReceipt.localTotals.blockedBots,1);
 quarantined=true;const partial=await vm.runInContext("syncNowInternal({explicit:true})",c);assert.equal(partial.ok,false);assert.equal(partial.partial,true);assert.equal(partial.receipt,undefined);
 console.log("PASS v0.3.37 explicit block mutations, failed write and local-only receipt/quarantine: "+file);
}
(async()=>{for(const path of process.argv.slice(2))await run(path)})().catch(e=>{console.error(e);process.exitCode=1;});
