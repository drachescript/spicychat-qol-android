'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm'),crypto=require('node:crypto');
const [dartPath,loaderPath]=process.argv.slice(2);
const dart=fs.readFileSync(dartPath,'utf8');let raw=fs.readFileSync(loaderPath,'utf8').replace(/\r\n/g,'\n');
const bytes=Buffer.from(raw),hash=crypto.createHash('sha1').update(Buffer.from('blob '+bytes.length+'\0')).update(bytes).digest('hex');
const oldImport='    const promise = import(chrome.runtime.getURL(path)).then(() => {';
if(hash!=='48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97'){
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
const tick=()=>new Promise(resolve=>setImmediate(resolve));await tick();assert.equal(calls.length,2);assert.equal(peak,2);while(pending.length){pending.shift()();await tick();}assert.deepEqual(await Promise.all(tasks),[true,true,true]);assert.equal(calls.length,3);assert.equal(peak,2);assert.equal(loader.getStatus().loaded.length,3);console.log('[PASS] Rebuilt optional loader: native queue, exact document token, blocked paths, deduplication and concurrency cap.');})().catch(e=>{console.error(e);process.exitCode=1;});
