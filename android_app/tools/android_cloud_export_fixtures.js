const fs=require('node:fs'),assert=require('node:assert/strict');
const [exportPath,enginePath,mainPath,optionsPath]=process.argv.slice(2);
const source=fs.readFileSync(exportPath,'utf8'),engine=fs.readFileSync(enginePath,'utf8');
function between(s,a,b){const i=s.indexOf(a),j=s.indexOf(b,i+a.length);assert(i>=0&&j>i);return s.slice(i,j);}
const {verify,mounted}=new Function(between(source,'  function checkpointExportVerification(job)','  // Page ranges')+'\nreturn {verify:checkpointExportVerification,mounted:compareMountedExportIds};')();
const base={reason:'api-chain-start',rawUniqueCount:3,expectedCount:10,linksChecked:2};
assert.equal(verify(base).complete,true);assert.equal(verify(base).rawCountDifference,7);
for(const row of [{duplicateRawRows:1},{chainBreaks:1},{lastExpectedPrev:'dangling'},{mountedEvidence:{missing:1}},{countChanged:true},{checkpointWriteUnconfirmed:true}])assert.equal(verify({...base,...row}).complete,false);
assert.equal(mounted(new Set(['c','b','a']),['a','c']).orderMatches,true);
assert.equal(mounted(new Set(['c','b','a']),['c','a']).orderMatches,false);
const block=between(engine,"        if(action==='replace-short'){","        if(action==='append'){");
function run(old,message,oldest){const calls=[];let result,aborted,read;
 const pages={delete:(...args)=>calls.push(['delete',...args]),add:(...args)=>calls.push(['add',...args]),get:()=>read={result:oldest}};
 const jobs={put:(...args)=>calls.push(['put',...args])};
 const invoke=new Function('action','old','message','pages','jobs','scope','abort','IDBKeyRange', 'let result;'+block+'\nreturn result;');
 try{invoke('replace-short',old,message,pages,jobs,{key:'fixture'},e=>aborted=e,{bound:(a,b)=>[a,b]});if(read?.onsuccess)read.onsuccess();}catch(e){aborted=e;}
 return {calls,aborted};}
const old={jobId:'old',revision:4,rawUniqueCount:3,pages:1,reason:'api-exhausted'};
const page={rawIds:['c','b','a'],messages:[{id:'c',role:'user'},{id:'b',role:'assistant'},{id:'a',role:'user'}],rawRows:3,linkEvidence:[['c','b'],['b','a'],['a','']]};
const next={jobId:'next',revision:5,pages:1,reason:'api-exhausted',rawUniqueCount:3,rawRowsSeen:3,linksChecked:2,headIds:['c','b','a'],allActiveCount:3,standardCount:3};
const req={jobId:'old',revision:4,job:next,page};
assert.equal(run(old,req,{jobId:'old',rawIds:['a']}).calls.length,3);
for(const [m,root] of [[{...req,revision:3},{jobId:'old',rawIds:['a']}],[req,{jobId:'old',rawIds:['z']}],[{...req,page:{...page,linkEvidence:[['c','wrong'],['b','a']]}},{jobId:'old',rawIds:['a']}],[{...req,page:{...page,rawIds:['c','c','a']}},{jobId:'old',rawIds:['a']}]]){const r=run(old,m,root);assert(r.aborted);assert.equal(r.calls.length,0);}
// Ensure the merged ledger is sent within the same CAS and its baseline advances.
for(const path of [mainPath,optionsPath]){const js=fs.readFileSync(path,'utf8');assert(js.includes('payload[LIST_LEDGER_KEY] = nextLedger;'));assert(js.includes('cloudLedgerBaselines.set(ledger,JSON.stringify(ledger));'));}
console.log('[PASS] Native active-chain evidence, short replacement rejection/publication, and list+ledger CAS anchors');
