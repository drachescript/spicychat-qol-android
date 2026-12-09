'use strict';
// Static analysis only: never import or execute the extension's JavaScript.
const fs=require('node:fs'),crypto=require('node:crypto');
const acorn=require(process.env.COMPAT_ACORN_PATH||'acorn');
const input=JSON.parse(fs.readFileSync(0,'utf8'));
const hash=s=>crypto.createHash('sha256').update(s).digest('hex');
function analyze(src,anchors){
 let ast;
 try {ast=acorn.parse(src,{ecmaVersion:'latest',sourceType:'module',allowHashBang:true,locations:true});}
 catch(e){return {parsed:false,error:String(e.message).slice(0,200),anchors:[]};}
 const functions=[];
 function walk(n,parent){
   if(!n||typeof n!=='object'||typeof n.type!=='string')return;
   if(/^(FunctionDeclaration|FunctionExpression|ArrowFunctionExpression)$/.test(n.type)){
      let name=n.id?.name||null;
      if(!name&&parent?.type==='VariableDeclarator')name=src.slice(parent.id.start,parent.id.end);
      if(!name&&parent?.type==='AssignmentExpression')name=src.slice(parent.left.start,parent.left.end);
      if(!name&&['Property','MethodDefinition'].includes(parent?.type))name=src.slice(parent.key.start,parent.key.end);
      functions.push({start:n.start,end:n.end,name:name||'(anonymous)',line:n.loc.start.line,sha256:hash(src.slice(n.start,n.end))});
   }
   for(const [k,v] of Object.entries(n)){if(k==='loc')continue;if(Array.isArray(v))v.forEach(x=>walk(x,n));else if(v&&typeof v==='object')walk(v,n);}
 }
 walk(ast,null);
 return {parsed:true,functionCount:functions.length,anchors:anchors.map(a=>{
   const offsets=[];for(let i=src.indexOf(a);i>=0;i=src.indexOf(a,i+a.length))offsets.push(i);
   return {count:offsets.length,contexts:offsets.slice(0,4).map(start=>{
      const end=start+a.length;
      const owner=functions.filter(f=>f.start<=start&&f.end>=end).sort((a,b)=>(a.end-a.start)-(b.end-b.start))[0];
      return owner?{name:owner.name,line:owner.line,sha256:owner.sha256}:null;
   })};
 })};
}
process.stdout.write(JSON.stringify({baseline:analyze(input.baseline,input.anchors),candidate:analyze(input.candidate,input.anchors)}));
