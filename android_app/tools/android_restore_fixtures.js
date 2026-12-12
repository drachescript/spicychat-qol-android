'use strict';
// Exercise the real Android adapter against the exact shared core used in CI.
const fs = require('node:fs');
const assert = require('node:assert/strict');
const [dartPath, corePath] = process.argv.slice(2);
const dart = fs.readFileSync(dartPath,'utf8').replace(/\r\n/g,'\n');
let core = fs.readFileSync(corePath,'utf8').replace(/\r\n/g,'\n');
const start = dart.indexOf("if (file.endsWith('/core.js'))");
const end = dart.indexOf("if (file.endsWith('/main.js'))",start);
assert(start>=0 && end>start);
const block = dart.slice(start,end);
const pairs = [...block.matchAll(/\(r'''([\s\S]*?)''', r'''([\s\S]*?)'''\)/g)];
assert.equal(pairs.length,6);
const bytes = Buffer.from(core);
const hash = require('node:crypto').createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex');
assert(block.includes(`'${hash}'`),'Core source has not been reviewed for this adapter');
const strictGuard=block.match(/\bif\s*\(\s*const\s*\{([^}]+)\}\s*\.contains\s*\(\s*blob\s*\)\s*\)\s*\{\s*const\s+strictRestoreAnchor\b/);
assert(strictGuard,'Missing reviewed strict restoration guard');
const strictHashes=[...strictGuard[1].matchAll(/'([0-9a-f]{40})'/g)].map(m=>m[1]);
assert(strictHashes.length>0,'Empty strict restoration guard');
if (strictHashes.includes(hash)) {
  const strict=block.match(/const strictRestoreAnchor = r'''([\s\S]*?)'''/)?.[1];
  const legacy=block.match(/const legacyRestoreAnchor = r'''([\s\S]*?)'''/)?.[1];
  assert(strict&&legacy);assert.equal(core.split(strict).length,2);core=core.replace(strict,()=>legacy);
}
for(const [,old,next] of pairs){assert.equal(core.split(old).length,2,'Unique adapter anchor required');core=core.replace(old,()=>next);}
const a=core.indexOf('  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {');
const b=core.indexOf('\n  function rebuildBlockedStateFromCache()',a);
assert(a>=0 && b>a);
const functionBody=core.slice(a,b);
function fixture(){
  let rev=4, epoch=1, dirty=[], complete=true, reads=[], applied=[], projection={}, race=false, fail=false;
  const DS={androidRestoreRevision:4, OPENED_KEY:'opened',BLOCKED_BOTS_KEY:'blocked',CHAT_ORGANIZER_KEY:'folders',PERSONAS_KEY:'persona',LEGACY_PERSONAS_KEY:'legacy',
    DEFAULT_SETTINGS:{enabled:true},state:{persistedSettings:{enabled:true,quickDislikeOnBlock:false,quickDislikeIdleEnabled:false,oocTemplates:[]}},
    foregroundWorkToken:()=>epoch,settingNameFromStorageKey:k=>k.startsWith('dsSettingV1:'),normalizeOocTemplates:v=>v||[],
    storageGet:async(keys,options)=>{reads.push({keys,options});if(fail)throw Error('storage unavailable');if(race)rev++;return projection;},
    applyStorageChanges:changes=>applied.push(changes)};
  const window={flutter_inappwebview:{callHandler:async(name,since)=>{assert.equal(name,'androidStorageChangesSince');return {ok:true,revision:rev,keys:dirty,complete};}}};
  new Function('DS','window','requireCurrent','lifecycle','recordBackoff',functionBody)(DS,window,token=>{if(token!==epoch)throw Error('stale owner');},{isRestriction:()=>false},new Map());
  return {DS,reads,applied,set:(v)=>{if('rev'in v)rev=v.rev;if('dirty'in v)dirty=v.dirty;if('projection'in v)projection=v.projection;if('complete'in v)complete=v.complete;if('race'in v)race=v.race;if('fail'in v)fail=v.fail;}};
}
(async()=>{
  let f=fixture();assert.deepEqual(await f.DS.refreshAndroidSharedState(),{settingsChanged:false,sharedKeysChanged:false});assert.equal(f.reads.length,0);
  f=fixture();f.set({rev:5,dirty:['folders'],projection:{folders:{meta:{one:{}}}}});await f.DS.refreshAndroidSharedState();assert.equal(f.DS.androidRestoreRevision,5);assert.equal(f.applied.length,1);assert.deepEqual(f.reads[0].keys,['folders']);assert.equal(f.reads[0].options.strict,true);
  f=fixture();f.set({rev:5,dirty:['folders'],projection:{folders:{meta:[]}}});if(core.includes('Invalid folder projection')){await assert.rejects(f.DS.refreshAndroidSharedState());assert.equal(f.applied.length,0);assert.equal(f.DS.androidRestoreRevision,4);}
  f=fixture();f.set({rev:5,dirty:['blocked'],projection:{}});await assert.rejects(f.DS.refreshAndroidSharedState());assert.equal(f.applied.length,0);
  f=fixture();f.set({rev:5,dirty:['folders'],projection:{folders:{meta:{}}},race:true});await assert.rejects(f.DS.refreshAndroidSharedState());assert.equal(f.applied.length,0);assert.equal(f.DS.androidRestoreRevision,4);
  f=fixture();f.set({rev:5,dirty:['settings'],projection:{},fail:true});await assert.rejects(f.DS.refreshAndroidSharedState());assert.equal(f.applied.length,0);
  f=fixture();f.set({rev:5,dirty:['persona'],projection:{persona:[],legacy:[]}});await f.DS.refreshAndroidSharedState();assert(f.reads[0].keys.includes('persona')&&f.reads[0].keys.includes('legacy'));
  console.log('[PASS] Revision-aware restore: idle, strict reads, folders, missing lists, races, failed reads and Persona pair.');
})().catch(e=>{console.error(e);process.exitCode=1;});
