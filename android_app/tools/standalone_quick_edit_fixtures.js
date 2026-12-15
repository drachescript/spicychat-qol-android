const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('android_app/lib/services/standalone_my_chatbot_edit.dart','utf8');
const match = source.match(/r'''([\s\S]*?)'''/);
if (!match) throw new Error('Missing standalone script');
new vm.Script(match[1]);
const window = {};
window.top = window;
vm.runInNewContext(match[1], {window, location:{protocol:'https:',hostname:'spicychat.ai',pathname:'/chat/abc'}});
if (window.__dsStandaloneMyChatbotEdit) throw new Error('Unexpected activation on chat page');
vm.runInNewContext(match[1], {window, location:{protocol:'https:',hostname:'untrusted.example',pathname:'/my-creations/chatbots'}});
if (window.__dsStandaloneMyChatbotEdit) throw new Error('Unexpected activation on untrusted site');
console.log('Standalone quick edit syntax and off-route gates passed');

const essentials = fs.readFileSync('android_app/lib/services/standalone_chat_essentials.dart','utf8').match(/r'''([\s\S]*?)'''/);
if(!essentials)throw new Error('Missing chat essentials script');
const source2=essentials[1]+'(true,true);';
new vm.Script(source2);
for(const location of [
  {origin:'https://untrusted.example',pathname:'/chat/a/b'},
  {origin:'https://spicychat.ai',pathname:'/chat/a',search:''},
  {origin:'https://spicychat.ai',pathname:'/home',search:''}
]){
  const w={};w.top=w;
  vm.runInNewContext(source2,{window:w,location});
  if(w.__dsStandaloneChatEssentials)throw new Error('Unexpected chat essentials activation');
}
console.log('Standalone chat essentials syntax and off-route gates passed');

// Exercise the exact recovery storage functions without a browser DOM.
// The production script does not expose a storage test hook.
const storageStart=essentials[1].indexOf('  function readStore()');
const storageEnd=essentials[1].indexOf('  function createButton(');
if(storageStart<0||storageEnd<=storageStart)throw new Error('Missing recovery storage functions');
const map=new Map();
let currentId='/chat/one/first';
const ctx={
  sessionStorage:{getItem:k=>map.get(k)||null,setItem:(k,v)=>map.set(k,v)},
  identity:()=>currentId,storageKey:'test',maxEntries:6,maxText:65536,
  maxAge:6*60*60*1000,recoveryEnabled:true
};
const storage=vm.runInNewContext(essentials[1].slice(storageStart,storageEnd)+'\n({read,write,readStore})',ctx);
const assert=require('node:assert/strict');
assert.equal(storage.write('draft','  exact Unicode 🐉\ntext  '),true);
assert.equal(storage.read('draft').value,'  exact Unicode 🐉\ntext  ');
assert.equal(storage.write('attempt','original'),true);
currentId='/chat/one/second';
assert.equal(storage.read('attempt'),undefined);
assert.equal(storage.write('draft','second'),true);
currentId='/chat/one/first';
assert.equal(storage.read('attempt').value,'original');
assert.equal(storage.write('attempt','x'.repeat(65537)),false);
assert.equal(storage.read('attempt').value,'original');
assert.equal(storage.write('attempt',''),true);
assert.equal(storage.read('attempt'),undefined);
for(let i=0;i<10;i++){currentId='/chat/a/'+i;storage.write('draft','d'+i);}
assert.equal(storage.readStore().length,6);
map.set('test',JSON.stringify([{id:currentId,kind:'draft',value:'old',at:Date.now()-7*3600000}]));
assert.equal(storage.read('draft'),undefined);
console.log('Standalone bounded recovery storage fixtures passed');
