'use strict';
// Isolated predicate fixture from the actual proposed transformed source.
const fs=require('node:fs'),assert=require('node:assert/strict');
const source=fs.readFileSync(process.argv[2],'utf8');
const expression='row.accountScope&&modelFields.some(k=>!!row[k])&&!window.__spicyChatQolAndroidApp?reply.ledgerSaved===1:reply.retained===1';
assert.equal(source.split(expression).length,2);
const run=new Function('row','modelFields','window','reply','return reply?.ok&&('+expression+');');
const model={accountScope:'fixture',model:'test'};
const fields=['model'];
assert.equal(run(model,fields,{__spicyChatQolAndroidApp:true},{ok:true,retained:1}),true);
assert.equal(run(model,fields,{__spicyChatQolAndroidApp:true},{ok:true,retained:0,ledgerSaved:1}),false);
assert.equal(run(model,fields,{},{ok:true,retained:1,ledgerSaved:0}),false);
assert.equal(run(model,fields,{},{ok:true,ledgerSaved:1}),true);
assert.equal(run({model:'test'},fields,{},{ok:true,retained:1}),true);
assert.equal(run(model,fields,{__spicyChatQolAndroidApp:true},{ok:false,retained:1}),false);
assert.equal(run(model,fields,{__spicyChatQolAndroidApp:true},{ok:true,retained:true}),false);
console.log('PASS: 7 actual adapted generation acknowledgement predicate cases (not full recovery queue)');
