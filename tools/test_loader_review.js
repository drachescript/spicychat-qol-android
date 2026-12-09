'use strict';
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm');
const s=fs.readFileSync(process.argv[2],'utf8');
function between(a,b){const i=s.indexOf(a),j=s.indexOf(b,i+a.length);assert(i>=0&&j>i);return s.slice(i,j);}
const modules=between('const MODULES = Object.freeze({','\n\n  // v0.2.92');
const context=between('  let contextInvalidated = false;','  let startupPriority;');
const queue=between('  const pendingAndroidModules = [];','  function wanted(settings');
function harness(){
 let active=0,max=0,paused=false,valid=true,requests=[],warnings=[];
 const window={__spicyChatQolAndroidApp:true,__spicyChatQolAndroidDocumentToken:'fixture-document',__dsAndroidUnavailableOptionalPaths:[],flutter_inappwebview:{callHandler(name,p,token){assert.equal(name,'dsLoadOptionalQolModule');assert.equal(token,'fixture-document');active++;max=Math.max(max,active);return new Promise((resolve,reject)=>requests.push({p,resolve:v=>{active--;resolve(v)},reject:e=>{active--;reject(e)}}))}}};
 const DS={isQolPausedForTab:()=>paused,isExtensionContextValid:()=>valid,diagEvent(){}};
 const ctx=vm.createContext({window,DS,performance:{now:()=>1},console:{warn:(...x)=>warnings.push(x)},chrome:{runtime:{getURL(){throw Error('Desktop URL resolver called on Android')}}}});
 const script=modules+'\n'+context+'\nconst jobs=new Map(),failed=new Map(),loaded=new Set();function has(n){return Object.hasOwn(MODULES,n);}\n'+queue+'\n globalThis.fixture={ensure,loaded,failed};';
 new vm.Script(script).runInContext(ctx);
 return {ensure:ctx.fixture.ensure,window,requests,max:()=>max,paused:v=>paused=v,valid:v=>valid=v,loaded:ctx.fixture.loaded,failed:ctx.fixture.failed};
}
const tick=()=>new Promise(resolve=>setImmediate(resolve));
(async()=>{
 let h=harness();
 assert.equal(await h.ensure('unknown-module'),false);
 assert.equal(await h.ensure('__proto__'),false);
 assert.equal(await h.ensure('archive-community-themes'),false);
 assert.equal(await h.ensure('creator-tools-integration'),false);
 h.window.__dsAndroidUnavailableOptionalPaths=['content/chat-list.js'];
 assert.equal(await h.ensure('chat-list'),false);
 assert.equal(h.requests.length,0);
 h=harness();const a=h.ensure('chat-list');assert.equal(h.ensure('chat-list'),a);
 const b=h.ensure('chat-search'),c=h.ensure('chat-nudges');await tick();
 assert.equal(h.requests.length,2);assert.equal(h.max(),2);
 h.requests[0].resolve({ok:true});await tick();assert.equal(h.requests.length,3);
 h.requests[1].resolve({ok:true});h.requests[2].resolve({ok:true});
 assert.equal(await a,true);assert.equal(await b,true);assert.equal(await c,true);assert.equal(h.max(),2);
 h=harness();h.paused(true);assert.equal(await h.ensure('chat-list'),false);assert.equal(h.requests.length,0);
 h=harness();delete h.window.flutter_inappwebview;assert.equal(await h.ensure('chat-list'),false);
 h=harness();const fail=h.ensure('chat-list');await tick();h.requests[0].resolve({ok:false,error:'rejected'});assert.equal(await fail,false);assert.equal(await h.ensure('chat-list'),false);assert.equal(h.requests.length,1);
 h=harness();h.valid(false);assert.equal(await h.ensure('chat-list'),false);h.valid(true);assert.equal(await h.ensure('chat-search'),false);assert.equal(h.requests.length,0);
 h=harness();const p=h.ensure('chat-list'),q=h.ensure('chat-search'),r=h.ensure('chat-nudges');await tick();h.valid(false);h.requests[0].resolve({ok:true});await tick();assert.equal(h.requests.length,2);h.requests[1].resolve({ok:true});await Promise.all([p,q,r]);assert.equal(await r,false);
 console.log('PASS: native loader exact-source fixture — allowlist, prototype rejection, desktop exclusion, dedup, two-request cap, bridge failure, pause, context invalidation, and document token');
})().catch(e=>{console.error(e);process.exitCode=1});
