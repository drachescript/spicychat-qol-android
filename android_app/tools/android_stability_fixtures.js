const fs=require('fs'),assert=require('assert');
const [exp,bridge]=process.argv.slice(2).map(p=>fs.readFileSync(p,'utf8'));
assert(exp.includes('Saved branch differs from current API prefix'));
assert(exp.includes('Save it as a partial export?'));
assert(exp.includes('status.complete===false'));
assert(bridge.includes('["0.3.22","0.3.23","0.3.24","0.3.25","0.3.26"]'));
assert(bridge.includes('payload.accountScope!==before.scope'));
console.log('v0.1.78 exact source guards passed (not live device verification)');
