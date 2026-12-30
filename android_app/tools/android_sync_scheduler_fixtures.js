"use strict";
const assert=require("node:assert/strict"), fs=require("node:fs"),vm=require("node:vm"),path=require("node:path");
(async()=>{
 const source=fs.readFileSync(path.join(__dirname,"../assets/js/bridge.js"),"utf8").replace(/\r\n/g,"\n");
 const a=source.indexOf("    let autoTimer = null;"),b=source.indexOf("  }\n})();",a);
 assert.ok(a>=0&&b>a);
 const scope="a".repeat(64),now=Date.now(),state={accountId:"a",deviceId:"d",automatic:true,paused:false,lastSyncAt:now,lastSyncAttemptAt:now};
 let active=true,events=[],timer,delay,scans=0,ordinary=0,scanner=0,fy=0;
 const preset={scope,cloudAccount:"a",deviceId:"d",role:"receiver",interval:5};
 const values={config:preset,scan:{mode:"disabled"},job:{key:scope},receipt:{key:scope},
   status:{scope,cloudAccount:"a",deviceId:"d",lastCheckAt:0},["fy:"+scope]:{scope,cloudAccount:"a",deviceId:"d",interval:5,lastCheckAt:0},["consent:"+scope]:true};
 const prefs={syncIntervalMinutes:720,mode:"two-way",listModes:{}};
 const ctx=vm.createContext({Date,Promise,Math,Number,Infinity,console,SCANNER_SYNC_CONFIG:"config",SCANNER_SCAN_CONFIG:"scan",SCANNER_JOB:"job",SCANNER_SYNC_STATUS:"status",SCANNER_RECEIPT:"receipt",AUTO_SYNC_FALLBACK_MS:180*60000,AUTO_SYNC_QUIET_MS:15*60000,
   syncForeground:()=>active,queued:async f=>f(),getSyncContext:async()=>({state,auth:{token:"x"},prefs}),storageGet:async keys=>Object.fromEntries(keys.map(k=>[k,values[k]])),
   cloudProviderSelected:async()=>true,getCloudBackoff:async()=>({}),anyListsActive:()=>false,initializeSelectedLists:async()=>{},armAndroidListUpload:async()=>{},recordFailure:async()=>{},syncNowInternal:async()=>{ordinary++;events.push("ordinary");return {ok:false};},
   scannerConfigMatches:(c,s)=>["receiver","producer","both"].includes(c?.role)&&c.cloudAccount===s.accountId&&c.deviceId===s.deviceId,
   scannerScope:s=>/^[a-f0-9]{64}$/.test(s||""),privateFyConfigKey:s=>"fy:"+s,privateFyConsentKey:s=>"consent:"+s,
   autoScannerRun:async()=>{scanner++;events.push("scanner");values.status.lastCheckAt=Date.now();},runAndroidScannerSlice:async()=>{scans++;events.push("scan");},
   setTimeout:(f,d)=>{timer=f;delay=d;return 1;},clearTimeout:()=>{timer=null;},document:{addEventListener:()=>{}},
   window:{addEventListener:()=>{},DragonScriptQoL:{maybeSyncPrivateForYou:async()=>{fy++;events.push("fy");values["fy:"+scope].lastCheckAt=Date.now();}}}
 });
 vm.runInContext(source.slice(a,b),ctx);
 const tick=async()=>{timer();for(let i=0;i<40;i++)await new Promise(r=>setImmediate(r));};
 await tick();assert.equal(ordinary,0);assert.equal(scanner,1);assert.equal(fy,1);assert.equal(scans,0);
 // Resume after suspension, private deadlines must not inherit ordinary quiet period.
 active=false;vm.runInContext("onSyncVisibility()",ctx);assert.equal(timer,null);
 active=true;values.status.lastCheckAt=0;values["fy:"+scope].lastCheckAt=0;vm.runInContext("onSyncVisibility()",ctx);assert.equal(delay,1200);await tick();assert.equal(scanner,2);assert.equal(fy,2);
 // Producer: due ordinary and scanner proceed despite ordinary failure; native scan last.
 prefs.syncIntervalMinutes=30;state.lastSyncAt=0;state.lastSyncAttemptAt=0;values.config={...preset,role:"both"};values.scan.mode="background";values.status.lastCheckAt=0;values["fy:"+scope].lastCheckAt=0;events=[];vm.runInContext("lastAutoAttempt=0; lastAutoSuccess=0",ctx);
 await tick();assert.deepEqual(events,["ordinary","scanner","fy","scan"]);
 // Native-admitted background window runs only due ordinary sync.
 const bgStart=source.indexOf("    const runDueOrdinary=");
 const bgEnd=source.indexOf("    let autoTimer = null;",bgStart);
 assert.ok(bgStart>=0&&bgEnd>bgStart);
 let admitted=true;
 const bg=vm.createContext({Date,Promise,Number,ordinaryBackgroundDeadline:0,syncQueued:0,syncChain:Promise.resolve(),
   syncForeground:()=>active,anyListsActive:()=>false,getSyncContext:async()=>({state,auth:{token:"x"},prefs}),
   cloudProviderSelected:async()=>true,getCloudBackoff:async()=>({}),
   syncNowInternal:async()=>{ordinary++;return {ok:true,receipt:{}};},
   window:{flutter_inappwebview:{callHandler:async name=>name==="androidBackgroundCloudAllowed"&&admitted}}
 });
 vm.runInContext(source.slice(bgStart,bgEnd),bg);
 const background=()=>bg.window.__dsAndroidRunDueBackgroundCloudSync();
 active=false; state.lastSyncAt=0;state.lastSyncAttemptAt=0;
 const before=ordinary;assert.equal(await background(),"completed");assert.equal(ordinary,before+1);
 admitted=false;assert.equal(await background(),"deferred");assert.equal(ordinary,before+1);
 admitted=true;active=true;assert.equal(await background(),"skipped");
 assert.equal(ordinary,before+1);
 const resume=()=>bg.window.__dsAndroidResumePendingCloudSync();
 state.lastSyncAt=0;state.lastSyncAttemptAt=0;
 active=false;assert.equal(await resume(),"deferred");
 active=true;state.lastSyncAttemptAt=Date.now();assert.equal(await resume(),"completed");
 assert.equal(ordinary,before+2);
 bg.window.__dsAndroidOptionsSyncPaused=true;
 assert.equal(await resume(),"deferred");
 bg.window.__dsAndroidOptionsSyncPaused=false;
 state.lastSyncAt=Date.now();assert.equal(await resume(),"skipped");
 state.lastSyncAt=0;vm.runInContext("syncQueued=1",bg);
 assert.equal(await resume(),"deferred");
 vm.runInContext("syncQueued=0",bg);
 assert.equal(ordinary,before+2);
 console.log("PASS restart catch-up, owner fencing and no extra work before due");
 console.log("PASS bounded native-admitted ordinary background sync");
 console.log("PASS independent due times, resume catch-up, receive-only, ordinary failure isolation and cloud-first scheduling");
})().catch(e=>{console.error(e);process.exitCode=1;});
