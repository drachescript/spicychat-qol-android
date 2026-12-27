'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
async function test(path) {
  const src=fs.readFileSync(path,'utf8');
  const a=src.indexOf('  function settingDiff('), b=src.indexOf('  // Android sync is owned',a);
  assert(a>=0&&b>a);
  const clone=v=>JSON.parse(JSON.stringify(v));
  let local={color:'red',size:1}, baseline={version:1,accountId:'a',deviceId:'d',allowedKeys:[],revision:1,settings:clone(local)};
  let remote={changes:{size:2},deletedKeys:[],revision:2,hasMore:false}, sent=[],writes=0,stored=0,rev=1;
  const context={state:{accountId:'a',deviceId:'d'},auth:{token:'secret-fixture'},prefs:{mode:'two-way',allowedKeys:[]}};
  const scope={activeSyncReceipt:null,SETTINGS_BASELINE_KEY:'baseline',REVISION_KEY:'revision',INDEX_KEY:'index',MIGRATION_KEY:'migration',GRANULAR_PREFIX:'setting:',
    equalValue:(a,b)=>JSON.stringify(a)===JSON.stringify(b),sameAllowedKeys:(a,b)=>JSON.stringify(a)===JSON.stringify(b),cloudObject:v=>v&&typeof v==='object'&&!Array.isArray(v),
    now:()=>1,getSyncContext:async()=>context,storageGet:async()=>({baseline}),storageSet:async v=>{baseline=clone(v.baseline);stored++;return true;},saveStatePatch:async()=>{},saveDevicePrefs:async()=>{},
    currentLocalSettings:async()=>({settings:clone(local),index:Object.keys(local),rawIndex:Object.keys(local),rawRevision:rev,localRevision:rev}),
    api:async()=>clone(remote),filterChangesForDevice:(changes,deletedKeys)=>({changes,deletedKeys}),parseListDataKey:()=>false,
    pushPatchBatches:async(changes,deleted,opts)=>{sent.push(clone({changes,deleted,opts}));return {ok:true,revision:3};},
    compareCloudStorage:async(expected,payload)=>{writes++;for(const [k,v] of Object.entries(payload))if(k.startsWith('setting:')){const name=k.slice(8);if(v===null)delete local[name];else local[name]=v;}}
  };
  vm.createContext(scope);vm.runInContext(src.slice(a,b)+'\nthis.reconcile=reconcileOrdinarySettings;',scope);
  local.color='green';
  await scope.reconcile(context);
  assert.deepEqual(sent[0].changes,{color:'green'});assert.deepEqual(local,{color:'green',size:2});assert.equal(stored,1);
  local.color='purple'; remote={changes:{color:'blue'},deletedKeys:[],revision:4,hasMore:false};
  await assert.rejects(scope.reconcile(context),/Conflicting local/);
  assert.equal(local.color,'purple');assert.equal(sent.length,1);assert.equal(writes,1);
  remote={changes:{},deletedKeys:[],revision:2,hasMore:false};
  await assert.rejects(scope.reconcile(context),/incomplete or invalid/);
  baseline=null; context.state.lastLocalStorageRevision=0;
  await assert.rejects(scope.reconcile(context),/Unacknowledged local/);
  assert.equal(sent.length,1);assert.equal(stored,1);
  console.log('[PASS] independent settings deltas, conflict preservation, stale response and unknown baseline: '+path);
}
(async()=>{for(const path of process.argv.slice(2))await test(path);})().catch(e=>{console.error(e);process.exitCode=1;});
