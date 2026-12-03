'use strict';
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const [protectionPath, chatPath] = process.argv.slice(2);
const bot = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const conv = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const url = `https://spicychat.ai/chat/${bot}/${conv}`;
async function protectionTest() {
  let reply = {}, error = null;
  const chrome = {runtime:{lastError:null},storage:{local:{get(_keys, cb) {
    chrome.runtime.lastError = error; cb(reply); chrome.runtime.lastError = null;
  }}}};
  const ctx = vm.createContext({chrome,URL});
  vm.runInContext(fs.readFileSync(protectionPath,'utf8') + '\nthis.api={read:dsqReadProtectedConversations,parse:dsqParseProtectedConversations,matches:dsqProtectedConversationMatches};',ctx);
  const {read,parse,matches}=ctx.api;
  let ids=await read();assert.equal(ids.size,0);assert.equal(matches({url},ids),false);
  reply={dsqProtectedConversationsV1:[conv.toUpperCase()]};ids=await read();assert.equal(ids.has(conv),true);assert.equal(matches({url},ids),true);
  assert.equal(parse(`${url}\n${conv.toUpperCase()}`).ids.length,1);
  assert.equal(parse('https://example.com/chat/'+bot+'/'+conv).invalidLines.length,1);
  reply={dsqProtectedConversationsV1:['bad']};assert.equal(await read(),null);
  error={message:'unavailable'};assert.equal(await read(),null);assert.equal(matches({url},null),true);
}
function chatTest() {
  const src=fs.readFileSync(chatPath,'utf8');
  const start=src.indexOf('  let chatFillDiag = null;'), end=src.indexOf('  function resetChatFill()',start);
  assert(start>=0&&end>start);
  let clock=1000;
  const ctx=vm.createContext({window:{__spicyChatQolAndroidApp:true},DS:{isDiagnosticTraceActive:()=>false},Date:{now:()=>clock}});
  vm.runInContext(src.slice(start,end)+'\nthis.api={start:fillDiagStart,page:fillDiagPage,end:fillDiagTerminal,snapshot:window.__dsAndroidChatFillMetrics};',ctx);
  const {start:begin,page,end:finish,snapshot}=ctx.api;
  begin('automatic',{visible:8,loaded:20},clock);assert.equal(snapshot().inFlight,true);
  clock+=300;page('completed',{visible:15,loaded:40});
  begin('automatic',{visible:15,loaded:40},clock);clock+=400;finish('no-progress',{visible:15,loaded:40});
  let state=snapshot();assert.equal(state.attempted,2);assert.equal(state.completed,1);assert.equal(state.interrupted,1);assert.equal(state.sessions,1);assert.equal(state.durationMs,700);assert.equal(state.lastVisible,15);assert.equal(state.inFlight,false);
  state.completed=500;assert.equal(snapshot().completed,1);
}
(async()=>{await protectionTest();chatTest();console.log('[PASS] Protected conversation preference and bounded pagination counter fixtures.');})().catch(e=>{console.error(e);process.exitCode=1;});
