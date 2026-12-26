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

// Exercise exact card matching without an actual conversation or network.
const blocker = fs.readFileSync('android_app/assets/native/standalone-blocking.js', 'utf8');
const start = blocker.indexOf('  const mark =');
const end = blocker.indexOf('  const apply =');
assert(start >= 0 && end > start);
const botId = '12345678-1234-1234-1234-123456789abc';
const other = '87654321-4321-4321-4321-cba987654321';
const locationBlock = {origin:'https://spicychat.ai',pathname:'/home'};
const config = {ids:[botId],names:['blocked name'],tags:['fantasy'],creators:['blockedcreator'],words:['blocked phrase']};
const check = vm.runInNewContext(blocker.slice(start,end)+'\n({matches,bot})',
  {config,location:locationBlock,URL,Set});
function card(id,{text='',creator='',tag='',name='',second=null}={}) {
  const anchors=[{getAttribute:()=>'/chat/'+id}];
  if(second) anchors.push({getAttribute:()=>'/chat/'+second});
  return {
    matches:()=>false,textContent:text,
    querySelector:()=>name?{textContent:name,getAttribute:()=>null}:null,
    querySelectorAll:selector=>selector==='a[href]'?anchors:
      selector.includes('creator')&&creator?[{getAttribute:()=>'/creator/'+creator}]:
      selector.includes('Tag')&&tag?[{textContent:tag}]:[]
  };
}
assert(check.matches(card(botId)));
assert(!check.matches(card(other)));
assert(check.matches(card(other,{name:'Blocked Name'})));
assert(check.matches(card(other,{creator:'blockedcreator'})));
assert(check.matches(card(other,{tag:'Fantasy'})));
assert(check.matches(card(other,{text:'A blocked phrase'})));
assert(!check.matches(card(botId,{second:other})));
locationBlock.pathname='/chat/'+botId;
assert(!check.matches(card(botId)));
new vm.Script(blocker+'({ids:[]});');
const untrusted={};untrusted.top=untrusted;
vm.runInNewContext(blocker+'({ids:[]});',{window:untrusted,location:{origin:'https://example.invalid'}});
console.log('Standalone blocker exact identity, listing scope, word/tag/creator and foreign-origin guards passed');

const nativeWorld=fs.readFileSync('android_app/android/app/src/main/kotlin/uk/drache/spicychatqol/NativeExtensionView.kt','utf8');
assert(nativeWorld.includes('WebViewCompat.getExecutionWorld'));
assert(nativeWorld.includes('INJECTION_EVENT_DOCUMENT_START'));
assert(nativeWorld.includes('setOf("https://spicychat.ai")'));
assert(!nativeWorld.includes('addJavascriptInterface'));
assert(!nativeWorld.includes('evaluateJavascript'));
console.log('Native optional runtime source admission guards passed (not physical-device verification)');
