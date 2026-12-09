'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict');
const s=fs.readFileSync(process.argv[2],'utf8');
const a=s.indexOf('  const exportModelFields='),b=s.indexOf('  function styleSnapshot(',a);
assert(a>=0&&b>a);const source=s.slice(a,b);
const conv='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',id='cccccccc-cccc-cccc-cccc-cccccccccccc',scope='a'.repeat(64),at=Date.parse('2026-12-08T00:00:00Z');
let account=scope,route=true,reads=0,pending={},importedScope=null,changeImported=false;
const DS={canStartForegroundWork:()=>true,readObservedAccountScope:async()=>({scope:account,importedScope}),storageGet:async(key,opts)=>{assert.equal(opts.strict,true);reads++;if(changeImported)importedScope='d'.repeat(64);return {[key]:pending}}};
const fn=new Function('DS','EXPORT_UUID','exportSameChat',source+'\nreturn {time:exportMessageTimestamp,metadataFor:exportMetadataFor,recover:recoverExportModels};')(DS,/^[a-f0-9-]{36}$/,()=>route);
const ids={conversationId:conv},m={id,role:'bot',createdAt:'2026-12-08T00:00:00Z'};
assert.equal(fn.time(m.createdAt),at);assert.equal(fn.time(String(at)),at);assert.equal(fn.time('bad'),null);
const record={id,conversationId:conv,createdAt:at,role:'bot',accountScope:scope,actualModel:'Model A',modelResponseObserved:true};
assert.equal(fn.metadataFor(m,{[id]:record},ids).actualModel,'Model A');assert(!Object.hasOwn(fn.metadataFor(m,{[id]:record},ids),'accountScope'));
for(const r of [{...record,conversationId:'other'},{...record,createdAt:at+1},{...record,role:'user'}])assert.equal(fn.metadataFor(m,{[id]:r},ids).actualModel,undefined);
(async()=>{const k=id+':'+at;pending={[k]:record};let cache={},context={budget:1000};await fn.recover([m],cache,ids,context);assert.equal(cache[id].actualModel,'Model A');assert.equal(cache[id].source,'retained-local-recovery-evidence');assert.equal(reads,1);
for(const r of [{...record,accountScope:'b'.repeat(64)},{...record,conversationId:'other'},{...record,createdAt:at+1},{...record,role:'user'},{...record,modelResponseObserved:false}]){pending={[k]:r};cache={};await fn.recover([m],cache,ids,{budget:1000});assert.deepEqual(cache,{})}
pending={[k]:record};cache={};changeImported=true;await fn.recover([m],cache,ids,{budget:1000});assert.deepEqual(cache,{});changeImported=false;
route=false;cache={};await fn.recover([m],cache,ids,{budget:1000});assert.deepEqual(cache,{});console.log('[PASS] Exact model timestamp, role, conversation, account and recovery rejection cases.');})().catch(e=>{console.error(e);process.exitCode=1});
