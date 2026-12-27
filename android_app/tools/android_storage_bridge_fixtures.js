'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm');
const [mainPath,optionsPath,corePath,enginePath]=process.argv.slice(2);
function section(s,start,end){const i=s.indexOf(start),j=s.indexOf(end,i+start.length);assert(i>=0&&j>i,`fixture anchor: ${start}`);return s.slice(i,j);}
async function bridgeTest(path,options){
  const src=fs.readFileSync(path,'utf8');
  const code=section(src,options?'  function checkedStorageReply(raw)':'  function storageReply(raw)', '\n  const storageOnChanged =');
  let reply='{}', calls=0;
  const call=async()=>{calls++;if(reply instanceof Error)throw reply;return reply;};
  const scope={call,window:{flutter_inappwebview:{callHandler:call}},runtime:{lastError:null},emitStorageChanges(){},valuesEqual:(a,b)=>a===b};
  vm.createContext(scope);vm.runInContext(code+'\nthis.local=storageLocal;',scope);
  assert.deepEqual(JSON.parse(JSON.stringify(await scope.local.get(['x']))),{});
  for (const failure of ['{"__dsAndroidStorageError":true,"error":"foreground-tab-required"}','{bad','null','[]',new Error('interrupted')]){
    reply=failure;await assert.rejects(scope.local.get(['x']));
    let seen=false;await scope.local.get(['x'],value=>{assert.equal(value,undefined);assert(scope.runtime.lastError?.message);seen=true;});assert(seen);assert.equal(scope.runtime.lastError,null);
  }
  reply='{"__dsAndroidStorageError":true,"error":"storage-read-failed"}';
  const before=calls;await assert.rejects(scope.local.getKeys());assert.equal(calls,before+1,'no full-store fallback');
  reply='{"x":7}';assert.equal((await scope.local.get(['x'])).x,7);
}
async function coreTest(){
  const core=fs.readFileSync(corePath,'utf8');
  const body=section(core,'  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {','\n  function rebuildBlockedStateFromCache()');
  let epoch=1,mode='ok',applied=[],keys=[];
  const DS={state:{persistedSettings:{}},DEFAULT_SETTINGS:{},normalizeOocTemplates:v=>v||[],PERSONAS_KEY:'currentPersona',LEGACY_PERSONAS_KEY:'legacyPersona',settingNameFromStorageKey:()=>false,foregroundWorkToken:()=>epoch,
    async storageGet(request){keys=request;if(mode==='reject')throw Error('foreground-tab-required');if(mode==='stale')epoch++;if(mode==='malformed')return [];if(mode==='failure')return {ok:false};return {settings:{enabled:true},legacyPersona:[1]};},applyStorageChanges(changes){applied.push(changes);}};
  new Function('DS','requireCurrent','lifecycle','recordBackoff',body)(DS,token=>{if(token!==epoch)throw Error('foreground-tab-required');},{isRestriction:v=>v?.error==='foreground-tab-required'},new Map());
  await DS.refreshAndroidSharedState(['currentPersona']);assert(keys.includes('currentPersona')&&keys.includes('legacyPersona'));
  assert(!Object.hasOwn(applied[0],'currentPersona'),'missing optional Persona projection must not delete cached state');assert.deepEqual(applied[0].legacyPersona.newValue,[1]);
  for(const value of ['reject','stale','malformed','failure']){mode=value;await assert.rejects(DS.refreshAndroidSharedState(['currentPersona']));assert.equal(applied.length,1);}
  mode='ok';await DS.refreshAndroidSharedState(['currentPersona']);assert.equal(applied.length,2);
}
function quotaTest(){
  const src=fs.readFileSync(enginePath,'utf8');
  const body=section(src,'function dsqQuotaNetworkEvidence(row){','function dsqRecoveryMatch(');
  const {recover,late,alias}=new Function(body+'\nreturn {recover:dsqQuotaRecoveredRow,late:dsqQuotaLateNetwork,alias:dsqQuotaMergeAliasEvidence};')();
  const pending={id:'id1',startedAt:100,kind:'normal',conversationKey:'conv',requestKey:'req',tier:'paid_basic'};
  const network={...pending,source:'network',at:150,status:0,outcome:'unconfirmed',reason:'network-failure'};
  const recovered=recover('account',pending,network,{at:160,responseKey:'reply'});
  assert.equal(recovered.outcome,'success');assert.equal(recovered.at,160);assert.equal(recovered.networkEvidence.outcome,'unconfirmed');assert.equal(recovered.tierEvidence,'native-header-near-request');
  const later={...network,status:200,at:170,outcome:'success',responseKey:'reply'};
  const merged=late(recovered,later);assert.equal(merged.at,160);assert.equal(merged.lateNetworkEvidence.status,200);
  assert.equal(late(merged,later),null);assert.equal(late(recovered,{...later,conversationKey:'other'}),null);
  assert.equal(alias(recovered,later).at,160);
}
(async()=>{await bridgeTest(mainPath,false);await bridgeTest(optionsPath,true);await coreTest();quotaTest();console.log('[PASS] Native bridge rejection/deletion, QoL Persona pair/ownership, and quota evidence fixtures.');})().catch(err=>{console.error(err);process.exitCode=1;});
