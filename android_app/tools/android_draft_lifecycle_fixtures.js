"use strict";
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict"),vm=require("node:vm");
const source=fs.readFileSync(path.join(__dirname,"../lib/screens/webview_screen.dart"),"utf8");
const start=source.indexOf("(() => {",source.indexOf("Future<void> _installNativeDraftObserver"));
const end=source.indexOf("'''",start);
const script=source.slice(start,end);
let value="draft",route="https://spicychat.ai/chat/bot/chat",timer,events=[],calls=[];
const el={matches:()=>true,isConnected:true,getClientRects:()=>[1],getAttribute:()=>null,closest:()=>null,get value(){return value;}};
const ctx=vm.createContext({URL,location:{get href(){return route;}},window:{flutter_inappwebview:{callHandler:async(...args)=>calls.push(args)}},document:{
 addEventListener:(name,fn)=>events.push([name,fn]),querySelectorAll:()=>[el]
},setTimeout:fn=>{timer=fn;},clearTimeout:()=>{timer=null;}});
vm.runInContext(script,ctx);
const input=events.find(e=>e[0]==="input")[1],click=events.find(e=>e[0]==="click")[1];
const edited=()=>ctx.window.__dsNativeDraftWasEdited();
assert.equal(edited(),false);
input({isTrusted:false,target:el});assert.equal(edited(),false);
input({isTrusted:true,target:el});assert.equal(edited(),true);timer();
assert.deepEqual(calls,[["androidDraftInput",route]]);
route+="\#anchor";assert.equal(edited(),true);
route="https://spicychat.ai/chat/bot/clone";assert.equal(edited(),false);
click({isTrusted:true,target:{closest:()=>true}});timer();assert.equal(calls.length,1);
click({isTrusted:true,target:{closest:()=>true}});value="";timer();assert.equal(calls.length,2);
assert.match(source,/if \(automatic && !durable\) return/);
assert.match(source,/window\.__dsNativeDraftWasEdited\(\)/);
assert.match(source,/if \(el\.value \|\| el\.disabled \|\| el\.readOnly/);
assert.match(source,/await _draftScope\(controller\) != scope/);
console.log("PASS draft trusted input, exact conversation, send-clear guard and restoration fences (simulated)");
