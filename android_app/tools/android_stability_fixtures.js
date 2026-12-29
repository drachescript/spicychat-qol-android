const fs=require('fs'),assert=require('assert'),crypto=require('crypto');
const [exp,bridge]=process.argv.slice(2).map(p=>fs.readFileSync(p,'utf8'));
const normalized=Buffer.from(exp.replace(/\r\n/g,'\n'));
const blob=crypto.createHash('sha1').update(Buffer.from('blob '+normalized.length+'\0')).update(normalized).digest('hex');
if(['54c74b637a92826f8ac1bc5e8cd2122624da8f14','53adbe29b734dd41326e3a3818ead8d33f79356f','932e97b6cadbc73349fc9cd9e1f62998dd10617d','97345f0301d3cf3b156bbc2605a86782e6661ce8','bd3f3905b2fb0a30b24b7361f22452cbfb4aafea','e61c9a2ad897383d52d46ecde18480d9b2b98341','dd4724b78542319e7311aaf7af09ca6a3b22d521','ecfcd701e9932b7c91f921d30e2a121cf6e0ba12','276b31ae3eb3da7bd9c543c2fef3026662740a03'].includes(blob)){
  assert(exp.includes('This capture is incomplete or unverified. Continue with the partial export?'));
  assert(exp.includes('Android captures are held in memory; they cannot resume after closing or reloading.'));
  assert(exp.includes('DS.isNativeAndroidStorage?.() || DS.androidLifecycle?.managed'));
}else{
  assert(exp.includes('Saved branch differs from current API prefix'));
  assert(exp.includes('Save it as a partial export?'));
}
if(['53adbe29b734dd41326e3a3818ead8d33f79356f','932e97b6cadbc73349fc9cd9e1f62998dd10617d','97345f0301d3cf3b156bbc2605a86782e6661ce8','bd3f3905b2fb0a30b24b7361f22452cbfb4aafea','e61c9a2ad897383d52d46ecde18480d9b2b98341','dd4724b78542319e7311aaf7af09ca6a3b22d521','ecfcd701e9932b7c91f921d30e2a121cf6e0ba12','276b31ae3eb3da7bd9c543c2fef3026662740a03'].includes(blob)){
  assert(exp.includes('ds-export-mobile-cancel'));
  assert(exp.includes('lock.mobilePageRequested=page;lock.cancelled=true;'));
}
if(blob==='932e97b6cadbc73349fc9cd9e1f62998dd10617d'){
  assert(exp.includes('DS.isNativeAndroidStorage?.() || DS.androidLifecycle?.managed || window.flutter_inappwebview?.callHandler'));
  assert(exp.includes('async function replaceShortGraph('));
}
if(['dd4724b78542319e7311aaf7af09ca6a3b22d521','ecfcd701e9932b7c91f921d30e2a121cf6e0ba12','276b31ae3eb3da7bd9c543c2fef3026662740a03'].includes(blob)){
  assert(exp.includes('async function catchUpBeforeOutput()'));
  assert(exp.includes('const prefixConflict=currentIds.length>savedPrefix.length||currentIds.some((id,i)=>id!==savedPrefix[i]);'));
  assert(exp.includes('verified=false;job=null; // Never turn the obsolete checkpoint into a partial current export.'));
}
assert(exp.includes('status.complete===false'));
assert(bridge.includes('["0.3.22","0.3.23","0.3.24","0.3.25","0.3.26","0.3.27","0.3.28","0.3.29","0.3.30","0.3.31","0.3.32","0.3.33","0.3.34","0.3.35","0.3.36","0.3.37","0.3.38"]'));
assert(bridge.includes('payload.accountScope!==before.scope'));
console.log('v0.1.78 exact source guards passed (not live device verification)');
