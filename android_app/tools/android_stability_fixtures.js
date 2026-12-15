const fs=require('fs'),assert=require('assert'),crypto=require('crypto');
const [exp,bridge]=process.argv.slice(2).map(p=>fs.readFileSync(p,'utf8'));
const normalized=Buffer.from(exp.replace(/\r\n/g,'\n'));
const blob=crypto.createHash('sha1').update(Buffer.from('blob '+normalized.length+'\0')).update(normalized).digest('hex');
if(blob==='54c74b637a92826f8ac1bc5e8cd2122624da8f14'){
  assert(exp.includes('This capture is incomplete or unverified. Continue with the partial export?'));
  assert(exp.includes('Android captures are held in memory; they cannot resume after closing or reloading.'));
  assert(exp.includes('DS.isNativeAndroidStorage?.() || DS.androidLifecycle?.managed'));
}else{
  assert(exp.includes('Saved branch differs from current API prefix'));
  assert(exp.includes('Save it as a partial export?'));
}
assert(exp.includes('status.complete===false'));
assert(bridge.includes('["0.3.22","0.3.23","0.3.24","0.3.25","0.3.26","0.3.27"]'));
assert(bridge.includes('payload.accountScope!==before.scope'));
console.log('v0.1.78 exact source guards passed (not live device verification)');
