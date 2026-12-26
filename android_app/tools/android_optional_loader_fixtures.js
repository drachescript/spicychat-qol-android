'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm'),crypto=require('node:crypto');
const [dartPath,loaderPath]=process.argv.slice(2);
// Cross-check every reviewed modern loader set, not just the current fixture.
const path=require('node:path');
const app=path.resolve(path.dirname(dartPath),'../..');
const updater=fs.readFileSync(path.join(app,'lib/services/qol_update_service.dart'),'utf8');
const sync=fs.readFileSync(path.join(app,'../update_android.ps1'),'utf8');
const extract=(source,pattern)=>{const match=source.match(pattern);assert(match,'Missing loader hash gate');return [...match[1].matchAll(/[a-f0-9]{40}/g)].map(m=>m[0]).sort();};
const runtime=extract(fs.readFileSync(dartPath,'utf8'),/final currentLoader = const \{([^}]+)\}/);
assert.deepEqual(extract(updater,/final reviewedLoader = const \{([^}]+)\}/),runtime,'Updater/runtime loader hash drift');
assert.deepEqual(extract(sync,/\$ReviewedLoader = \$LoaderBlob -in @\(([^)]+)\)/),runtime,'Sync/runtime loader hash drift');
const dart=fs.readFileSync(dartPath,'utf8');let raw=fs.readFileSync(loaderPath,'utf8').replace(/\r\n/g,'\n');
const bytes=Buffer.from(raw),hash=crypto.createHash('sha1').update(Buffer.from('blob '+bytes.length+'\0')).update(bytes).digest('hex');
const oldImport='    const promise = import(chrome.runtime.getURL(path)).then(() => {';
if(!['48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97','9c83bb40a0be908cb2b4ef7094a5ff242b8e2ee8','718280260ca099b7d08d5511013e02968c565bf3','7d7e76a8cf321e1217b8ead56eafb5babde33c6e','904f0138aad4285b05133553156d5d88edb9ac0f','752aa63f8caa139f10dc58bfda71c0a1fcdd5721','42e7c6349117622b093499eed787f1c49f11d109', 'f9e7f80cd7594023c58de33476f4a7cac82ca1db','fd08be7078c88ac6d977354b5aba313a25a408d1'].includes(hash)){
  // Historical supported fixtures may still use the previous native-loader shape.
  if(raw.includes(oldImport)){console.log('[SKIP] Historical optional loader; existing compatibility checks apply.');process.exit(0);}
  throw Error('Unknown optional loader identity');
}
const block=dart.slice(dart.indexOf("if (file.endsWith('/on-demand-modules.js'))"),dart.indexOf("// QoL's common platform layer"));
const queue=block.match(/\.replaceFirst\(ensureAnchor, r'''([\s\S]*?)'''\)/)?.[1];
const current=block.match(/currentLoader \? r'''([\s\S]*?)''' : r'''/)?.[1];
assert(queue&&current&&block.includes(hash));
const swap=(a,b)=>{assert.equal(raw.split(a).length,2);raw=raw.replace(a,()=>b);};
swap('  function ensure(name) {',queue);
swap('      if (!globalThis.chrome?.runtime?.getURL) { failed.set(name,"Module URL resolver unavailable"); return false; }','');
swap('      return import(chrome.runtime.getURL(path)).then(() => true);',current);
swap('    return list;','    return list.filter(name => !["archive-community-themes", "chat-lorebook-manager", "creator-tools-integration"].includes(name) && !window.__dsAndroidUnavailableOptionalPaths?.includes(MODULES[name]));');
let active=0,peak=0,calls=[],pending=[];const DS={state:{settings:{}},isExtensionContextValid:()=>true,isQolPausedForTab:()=>false};
const window={DragonScriptQoL:DS,__spicyChatQolAndroidApp:true,__spicyChatQolAndroidDocumentToken:'owner',__dsAndroidUnavailableOptionalPaths:['content/card-workflow.js'],flutter_inappwebview:{callHandler:(method,path,token)=>{assert.equal(method,'dsLoadOptionalQolModule');assert.equal(token,'owner');calls.push(path);peak=Math.max(peak,++active);return new Promise(resolve=>pending.push(()=>{active--;resolve({ok:true})}));}}};
const ctx={window,performance:{now:()=>0},location:{search:'',pathname:'/chats',href:'https://spicychat.ai/chats'},document:{hidden:false,hasFocus:()=>true},console,URLSearchParams,chrome:{runtime:{getURL(){throw Error('Desktop import forbidden')}}},setTimeout,clearTimeout};
vm.runInNewContext(raw,ctx);const loader=DS.optionalModuleLoader;assert(loader);
(async()=>{for(const name of ['__proto__','constructor','unknown','archive-community-themes','chat-lorebook-manager','creator-tools-integration','card-workflow'])assert.equal(await loader.ensure(name),false);
const names=['animation-control','chat-topbar','chat-tags'];for(const name of names)assert(loader.names.includes(name),name);const tasks=names.map(name=>loader.ensure(name));assert.equal(loader.ensure(names[0]),tasks[0]);
const tick=()=>new Promise(resolve=>setImmediate(resolve));await tick();assert.equal(calls.length,2);assert.equal(peak,2);while(pending.length){pending.shift()();await tick();}assert.deepEqual(await Promise.all(tasks),[true,true,true]);assert.equal(calls.length,3);assert.equal(peak,2);assert.equal(loader.getStatus().loaded.length,3);if(['9c83bb40a0be908cb2b4ef7094a5ff242b8e2ee8','718280260ca099b7d08d5511013e02968c565bf3','7d7e76a8cf321e1217b8ead56eafb5babde33c6e','904f0138aad4285b05133553156d5d88edb9ac0f','752aa63f8caa139f10dc58bfda71c0a1fcdd5721','42e7c6349117622b093499eed787f1c49f11d109', 'f9e7f80cd7594023c58de33476f4a7cac82ca1db','fd08be7078c88ac6d977354b5aba313a25a408d1'].includes(hash)){
  window.__dsAndroidUnavailableOptionalPaths.push('content/persona-reader.js');
  assert.equal(await loader.ensure('persona-full-backup'),false);
  assert.equal(calls.length,3);
  window.__dsAndroidUnavailableOptionalPaths.pop();
  assert.deepEqual(Array.from(loader.dependencies['persona-full-backup']),['persona-reader']);
  const backup=loader.ensure('persona-full-backup'),organizer=loader.ensure('persona-organizer');
  await tick();assert.equal(calls.length,4);assert.equal(calls[3],'content/persona-reader.js');
  pending.shift()();await tick();assert.equal(calls.length,6);
  assert.deepEqual(calls.slice(4).sort(),['content/persona-full-backup.js','content/persona-organizer.js']);
  while(pending.length){pending.shift()();await tick();}
  assert.deepEqual(await Promise.all([backup,organizer]),[true,true]);assert.equal(peak,2);
  assert.equal(loader.getStatus().loaded.length,6);
  console.log('[PASS] Shared Persona Reader: dependency rejection, deduplicated reader, dependent load ordering.');
}
console.log('[PASS] Rebuilt optional loader: native queue, exact document token, blocked paths, deduplication and concurrency cap.');})().catch(e=>{console.error(e);process.exitCode=1;});
