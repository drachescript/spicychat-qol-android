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
