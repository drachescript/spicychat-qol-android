'use strict';
// Exercise actual candidate core through the reviewed native adapter with stricter negative fixtures.
const fs=require('node:fs'),assert=require('node:assert/strict'),crypto=require('node:crypto');
const [dartPath,corePath]=process.argv.slice(2);
const dart=fs.readFileSync(dartPath,'utf8').replace(/\r\n/g,'\n'),raw=fs.readFileSync(corePath,'utf8').replace(/\r\n/g,'\n');
const block=dart.split("if (file.endsWith('/core.js')) {")[1].split("if (file.endsWith('/main.js'))")[0];
const blob=crypto.createHash('sha1').update('blob '+Buffer.byteLength(raw)+'\0').update(raw).digest('hex');
assert(block.includes("'"+blob+"'"));
let src=raw;const pairs=[...block.matchAll(/\(r'''([\s\S]*?)''',\s*r'''([\s\S]*?)'''\)/g)];assert.equal(pairs.length,6);
const strictGuard=block.match(/\bif\s*\(\s*const\s*\{([^}]+)\}\s*\.contains\s*\(\s*blob\s*\)\s*\)\s*\{\s*const\s+strictRestoreAnchor\b/);
assert(strictGuard,'Missing reviewed strict restoration guard');
const strictHashes=[...strictGuard[1].matchAll(/'([0-9a-f]{40})'/g)].map(m=>m[1]);
assert(strictHashes.length>0,'Empty strict restoration guard');
if (strictHashes.includes(blob)) {
  const strict=block.match(/const strictRestoreAnchor = r'''([\s\S]*?)'''/)?.[1];
  const legacy=block.match(/const legacyRestoreAnchor = r'''([\s\S]*?)'''/)?.[1];
  assert(strict&&legacy);assert.equal(src.split(strict).length,2);src=src.replace(strict,()=>legacy);
}
for(const [,a,b] of pairs){assert.equal(src.split(a).length,2);src=src.replace(a,()=>b);}
const start=src.indexOf('  DS.refreshAndroidSharedState = async function (dirtyKeys = []) {'),end=src.indexOf('\n  function rebuildBlockedStateFromCache()',start);assert(start>=0&&end>start);
function harness(){
 let mode='ok',epoch=1,rev=7,reads=0,applied=[],dirty=['folders'];
 const DS={androidRestoreRevision:6,CHAT_ORGANIZER_KEY:'folders',BLOCKED_BOTS_KEY:'blocked',FAVORITE_BOTS_KEY:'favorites',LATER_BOTS_KEY:'later',OPENED_KEY:'opened',PERSONAS_KEY:'persona',LEGACY_PERSONAS_KEY:'legacy',DEFAULT_SETTINGS:{},state:{persistedSettings:{}},normalizeOocTemplates:v=>v??[],settingNameFromStorageKey:()=>false,foregroundWorkToken:()=>epoch,
 async storageGet(keys,opts){assert.equal(opts?.strict,true,'strict required');reads++;if(mode==='stale')epoch++;if(mode==='read-reject')throw Error('read failed');if(mode==='race')rev++;if(mode==='malformed')return [];if(mode==='failure-object')return {ok:false};if(mode==='missing')return {};if(mode==='invalid-folder')return {folders:{meta:[]}};if(mode==='invalid-list')return {blocked:{ids:[]}};return {folders:{meta:{}}};},applyStorageChanges:v=>applied.push(v)};
 const window={flutter_inappwebview:{async callHandler(name){assert.equal(name,'androidStorageChangesSince');if(mode==='bad-revision')return {ok:true,revision:'7',keys:dirty,complete:true};if(mode==='bad-keys')return {ok:true,revision:rev,keys:null,complete:true};return {ok:true,revision:rev,keys:dirty,complete:true}}}};
 new Function('DS','window','requireCurrent','lifecycle','recordBackoff',src.slice(start,end))(DS,window,t=>{if(t!==epoch)throw Error('stale owner')},{isRestriction:r=>r?.ok===false},new Map());
 return {DS,applied,set:(m,k)=>{mode=m;if(k)dirty=k},reads:()=>reads};
}
(async()=>{
 let h=harness();await h.DS.refreshAndroidSharedState();assert.equal(h.applied.length,1);assert.equal(h.DS.androidRestoreRevision,7);
 for(const mode of ['stale','read-reject','race','malformed','failure-object','missing','invalid-folder','invalid-list','bad-revision','bad-keys']){
  h=harness();h.set(mode,mode==='invalid-list'?['blocked']:mode==='missing'?['blocked']:undefined);await assert.rejects(h.DS.refreshAndroidSharedState(),mode);assert.equal(h.applied.length,0,mode);assert.equal(h.DS.androidRestoreRevision,6,mode);
 }
 h=harness();h.set('ok',[]);await h.DS.refreshAndroidSharedState();assert.equal(h.reads(),0);assert.equal(h.applied.length,0);
 console.log('PASS: 10 strict restore rejection cases, successful folder restore and idle no-read case');
})().catch(e=>{console.error(e);process.exitCode=1});
