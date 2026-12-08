'use strict';
const fs=require('node:fs'), assert=require('node:assert/strict');
const src=fs.readFileSync(process.argv[2],'utf8');
const start=src.indexOf('  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {');
const end=src.indexOf('\n  function rebuildBlockedStateFromCache()',start);
assert(start>=0 && end>start);
const body=src.slice(start,end);
assert(body.includes('androidStorageChangesSince'));
function harness(){
  let epoch=1, calls=0, nativeCalls=0, mode='ok', applied=[], requests=[];
  const DS={PERSONAS_KEY:'persona',LEGACY_PERSONAS_KEY:'legacyPersona',BLOCKED_BOTS_KEY:'blocked',
    FAVORITE_BOTS_KEY:'favorites',LATER_BOTS_KEY:'later',OPENED_KEY:'opened',
    GRANULAR_SETTINGS_INDEX_KEY:'settings-index',GRANULAR_SETTINGS_MIGRATION_KEY:'migration',
    DEFAULT_SETTINGS:{},state:{persistedSettings:{}},normalizeOocTemplates:v=>v??[],
    settingNameFromStorageKey:()=>false,foregroundWorkToken:()=>epoch,androidRestoreRevision:7,
    async storageGet(keys){calls++;requests.push(keys);if(mode==='read-error')throw Error('read failed');
      if(mode==='stale')epoch++;
      if(mode==='malformed')return [];
      if(mode==='partial')return {persona:[1]};
      if(mode==='missing-settings')return {};
      if(mode==='missing-optional')return {legacyPersona:[2]};
      return Object.fromEntries(keys.map(k=>[k,k==='settings'?{enabled:true}:k==='blocked'?{ids:[],names:[]}:k==='favorites'||k==='later'?{ids:[]}:k==='opened'?[]:[1]]));
    },applyStorageChanges(changes){applied.push(changes);}};
  const window={flutter_inappwebview:{async callHandler(name,since){
    assert.equal(name,'androidStorageChangesSince');
    nativeCalls++;
    if(mode==='revision-error')return {ok:false};
    if(mode==='revision-race' && nativeCalls===2)return {ok:true,revision:9,keys:[],complete:true};
    if(mode==='no-change')return {ok:true,revision:8,keys:[],complete:true};
    if(mode==='missing-settings')return {ok:true,revision:8,keys:['settings'],complete:true};
    if(mode==='partial')return {ok:true,revision:8,keys:['blocked'],complete:true};
    if(mode==='full')return {ok:true,revision:8,keys:[],complete:false};
    return {ok:true,revision:8,keys:['persona'],complete:true};
  }}};
  new Function('DS','requireCurrent','lifecycle','recordBackoff','window',body)(DS,t=>{if(t!==epoch)throw Error('ownership changed');},{isRestriction:r=>r?.ok===false},new Map(),window);
  return {DS,applied,requests,mode:v=>mode=v,stats:()=>({calls,nativeCalls})};
}
(async()=>{
  let h=harness();await h.DS.refreshAndroidSharedState(['persona']);assert(h.requests[0].includes('persona')&&h.requests[0].includes('legacyPersona'));assert.equal(h.DS.androidRestoreRevision,8);assert.equal(h.applied.length,1);
  for(const mode of ['read-error','stale','malformed','partial','missing-settings','revision-error','revision-race']){
    h=harness();h.mode(mode);await assert.rejects(h.DS.refreshAndroidSharedState(['persona']),mode);assert.equal(h.applied.length,0,mode);assert.equal(h.DS.androidRestoreRevision,7,mode);
  }
  h=harness();h.mode('missing-optional');await h.DS.refreshAndroidSharedState(['persona']);assert(!Object.hasOwn(h.applied[0],'persona'),'omission is not deletion');assert.deepEqual(h.applied[0].legacyPersona.newValue,[2]);
  h=harness();h.mode('no-change');await h.DS.refreshAndroidSharedState([]);assert.equal(h.stats().calls,0);assert.equal(h.applied.length,0);
  h=harness();h.mode('full');await h.DS.refreshAndroidSharedState([]);assert(h.requests[0].includes('settings'));assert(h.requests[0].includes('blocked'));assert.equal(h.DS.androidRestoreRevision,8);
  console.log('PASS: transformed storage restoration, ownership, revision race, incomplete reads, missing optional keys and no-change path');
})().catch(e=>{console.error(e);process.exitCode=1;});
