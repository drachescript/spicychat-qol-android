'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict');
const s=fs.readFileSync(process.argv[2],'utf8');
const a=s.indexOf('  const exportModelFields='),b=s.indexOf('  function styleSnapshot(',a);
assert(a>=0&&b>a);const source=s.slice(a,b);
const conv='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',id='cccccccc-cccc-cccc-cccc-cccccccccccc',scope='a'.repeat(64),at=1796688000000;
const row={id,conversationId:conv,createdAt:at,role:'bot',accountScope:scope,actualModel:'Engine A',responseEngine:'Response Engine',modelResponseObserved:true};
let account=scope,route=true,pending={},ledger=[row],queries=0;
const DS={canStartForegroundWork:()=>true,readObservedAccountScope:async()=>({scope:account,importedScope:null}),storageGet:async(key,opts)=>{assert.equal(opts.strict,true);return {[key]:pending}}};
Object.defineProperty(globalThis,'chrome',{configurable:true,value:{runtime:{sendMessage:(message,reply)=>{queries++;assert.equal(message.type,'DSQ_MESSAGE_METADATA_LOOKUP');assert.equal(message.accountScope,scope);assert.equal(message.conversationId,conv);assert.deepEqual(message.refs,[{id,createdAt:at}]);reply({ok:true,rows:ledger});}}}});
const fn=new Function('DS','EXPORT_UUID','exportSameChat',source+'\nreturn {recover:recoverExportModels};')(DS,/^[a-f0-9-]{36}$/,()=>route);
const ids={conversationId:conv},m={id,role:'bot',createdAt:at};
(async()=>{
  let cache={};await fn.recover([m],cache,ids,{budget:100});assert.equal(cache[id].actualModel,'Engine A');assert.equal(cache[id].source,'retained-native-model-ledger');
  pending={[id+':'+at]:{...row,actualModel:'Engine B'}};cache={};await fn.recover([m],cache,ids,{budget:100});assert.equal(cache[id].actualModel,'Engine A');assert.equal(cache[id].conflictingModel,true);
  ledger=[{...row,settings:{temperature:0.8,topP:0.9}}];pending={[id+':'+at]:{...row,settings:{temperature:0.5,maxTokens:100}}};cache={};await fn.recover([m],cache,ids,{budget:100});assert.equal(cache[id].settings.temperature,0.8);assert.equal(cache[id].settings.maxTokens,100);assert.equal(cache[id].settingsSources.temperature,'native-model-ledger');assert.equal(cache[id].conflictingSettings,true);
  pending={};for(const wrong of [{...row,accountScope:'d'.repeat(64)},{...row,conversationId:id},{...row,createdAt:at+1},{...row,role:'user'},{...row,modelResponseObserved:false}]){ledger=[wrong];cache={};await fn.recover([m],cache,ids,{budget:100});assert.deepEqual(cache,{})}
  ledger=[row];route=false;cache={};await fn.recover([m],cache,ids,{budget:100});assert.deepEqual(cache,{});assert(queries>=7);
  console.log('[PASS] Native export ledger exact scope, timestamp, role, provenance and conflict tests.');
})().catch(e=>{console.error(e);process.exitCode=1});
