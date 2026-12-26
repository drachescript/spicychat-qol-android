/// Manual-only standalone adaptation of QoL failed-message-helper.js,
/// message-options.js, saved-chat-actions.js and composer-control.js.
/// The caller supplies opt-in booleans. No extension globals or network hooks.
const standaloneChatEssentialsScript = r'''
((editEnabled,recoveryEnabled) => {
  'use strict';
  if (window.top !== window || location.origin !== 'https://spicychat.ai') return;
  const route = () => location.pathname.replace(/^\/[a-z]{2}(?=\/)/i,'').replace(/\/+$/,'');
  const identity = () => {
    const p = route();
    // Do not guess an identity on a new/unassigned conversation.
    return /^\/chat\/[^/]+\/[^/]+$/i.test(p) ? p + location.search : '';
  };
  const key = '__dsStandaloneChatEssentials';
  if (window[key]) { window[key].refresh(); return; }
  const isSaved = () => /^\/chats\/[^/]+$/i.test(route());
  const onChat = () => !!identity();
  if (!isSaved() && !onChat()) return;
  const own = 'data-ds-standalone-chat-essential';
  const triggerSelector = 'button[aria-label="message-dropdown"],button[aria-label="EllipsisVertical-button"]';
  const composerSelector = '[data-testid="ChatV2MessageBox-Textarea-Input"],[data-testid="ChatComposer"] textarea,[data-testid="ChatMessageBox"] textarea';
  const sendSelector = 'button[aria-label="send-message"],button[aria-label="Send message"],button[title="Send message"]';
  const storageKey = 'dsAndroidStandaloneChatRecoveryV1';
  const maxText = 65536, maxEntries = 6, maxAge = 6 * 60 * 60 * 1000;
  let currentRoute = location.href, observer, timer, stopped = false, busy = false;
  const pending = new Set(), controls = new Set();
  let panel = null, draftTimer, pendingDraft = null;
  function visible(el) {
    if (!el?.isConnected || el.closest('[hidden],[inert],[aria-hidden="true"]')) return false;
    const rect = el.getBoundingClientRect(), style = getComputedStyle(el);
    return !!(rect.width && rect.height && style.display !== 'none' && style.visibility !== 'hidden');
  }
  function composer(field) {
    return field instanceof HTMLTextAreaElement && field.matches(composerSelector) &&
      !field.matches('[data-testid="MarkdownTextarea-AutosizeMeasure"],[aria-hidden="true"]') &&
      !field.closest('[id^="message-"],[role="dialog"],[aria-modal="true"],[hidden],[inert]') &&
      visible(field);
  }
  function findComposer() {
    const matches = Array.from(document.querySelectorAll(composerSelector)).filter(composer);
    return matches.length === 1 ? matches[0] : null;
  }
  function readStore() {
    try {
      const raw = sessionStorage.getItem(storageKey);
      if (!raw || raw.length > 900000) return [];
      const rows = JSON.parse(raw);
      if (!Array.isArray(rows)) return [];
      const now = Date.now();
      return rows.slice(0,maxEntries).filter(row => row && typeof row.id === 'string' &&
        row.id.length <= 512 && (row.kind === 'draft' || row.kind === 'attempt') &&
        typeof row.value === 'string' && row.value.length <= maxText &&
        Number.isFinite(row.at) && now >= row.at && now-row.at <= maxAge);
    } catch (_) { return []; }
  }
  function read(kind) { return readStore().find(row => row.id === identity() && row.kind === kind); }
  function write(kind,value) {
    const id = identity();
    if (!recoveryEnabled || !id || id.length > 512 || typeof value !== 'string' ||
        value.length > maxText) return false;
    const rows = readStore().filter(row => !(row.id === id && row.kind === kind));
    if (value.trim()) rows.unshift({id,kind,value,at:Date.now()});
    try {
      sessionStorage.setItem(storageKey, JSON.stringify(rows.slice(0,maxEntries)));
      return true;
    } catch (_) { return false; }
  }
  function createButton(label,action) {
    const b = document.createElement('button');
    b.type = 'button'; b.setAttribute(own,'1'); b.textContent=label;
    b.style.cssText='min-width:24px;min-height:28px;padding:2px 6px;border-radius:5px;color:inherit;background:transparent;border:1px solid currentColor';
    b.addEventListener('click',e => {
      e.preventDefault(); e.stopPropagation();
      if (e.isTrusted && !stopped) action(b);
    },true);
    return b;
  }
  function clearPanel() { panel?.remove(); panel=null; }
  function renderRecovery() {
    if (!recoveryEnabled || !onChat()) { clearPanel(); return; }
    const field = findComposer();
    const draft = read('draft'), attempt = read('attempt');
    // Error screens can remove the composer entirely. Preserve manual copy.
    const error = document.querySelector('[data-testid="ChatSendErrorBanner"]');
    const page = document.querySelector('[data-testid="ChatPage"]');
    const anchor = field || (visible(error) ? error : null);
    const host = anchor?.parentElement || (visible(page) ? page : null);
    if (!host || (!draft && !attempt)) { clearPanel(); return; }
    const signature = String(!!draft) + ':' + String(!!attempt);
    if (panel?.isConnected && panel.parentElement === host &&
        panel.dataset.recoverySignature === signature) return;
    clearPanel();
    const id = identity();
    panel=document.createElement('div');
    panel.setAttribute(own,'1');panel.dataset.recoverySignature=signature;
    panel.style.cssText='display:flex;flex-wrap:wrap;align-items:center;gap:4px;font-size:12px';
    const notice=document.createElement('span');
    notice.textContent='Session recovery · send status unverified';
    panel.append(notice);
    const same = () => identity() === id && panel?.isConnected;
    async function copy(kind) {
      if (!same()) return;
      const value=read(kind)?.value;
      if (!value) { notice.textContent='No saved text.'; return; }
      try { await navigator.clipboard.writeText(value); if(same())notice.textContent='Copied saved text.'; }
      catch (_) {
        if(!same())return;
        const existing=panel.querySelector('textarea');
        if(existing)existing.remove();
        const copyField=document.createElement('textarea');
        copyField.readOnly=true;
        copyField.value=value;
        copyField.setAttribute('aria-label','Saved text for manual copy');
        copyField.style.cssText='width:100%;min-height:60px';
        panel.append(copyField);
        copyField.focus();
        copyField.select();
        notice.textContent='Select and copy the saved text.';
      }
    }
    function restore(kind) {
      if (!same()) return;
      const text=read(kind)?.value, target=findComposer();
      if (!text || !target || target.value !== '' || target.disabled || target.readOnly) {
        notice.textContent='Restore needs an empty, enabled composer.'; return;
      }
      const setter=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value')?.set;
      if (!setter) return;
      setter.call(target,text);
      target.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertReplacementText',data:text}));
      target.dispatchEvent(new Event('change',{bubbles:true}));
      notice.textContent='Restored; not sent.';
    }
    if(attempt) { panel.append(createButton('Copy last send',()=>void copy('attempt')),
        createButton('Restore last send',()=>restore('attempt'))); }
    if(draft) { panel.append(createButton('Copy draft',()=>void copy('draft')),
        createButton('Restore draft',()=>restore('draft'))); }
    panel.append(createButton('Clear recovery',()=>{if(same()){
      write('draft','');write('attempt','');clearPanel();
    }}));
    if (anchor) anchor.insertAdjacentElement('afterend',panel);
    else host.append(panel);
  }
  function refreshRecovery() { renderRecovery(); }
  function flushDraft() {
    clearTimeout(draftTimer); draftTimer=undefined;
    const next=pendingDraft;pendingDraft=null;
    if(next&&next.id===identity()&&write('draft',next.value))refreshRecovery();
  }
  function captureDraft(event) {
    if (!recoveryEnabled || !onChat() || !event.isTrusted || !composer(event.target)) return;
    if(event.target.value.length>maxText)return;
    pendingDraft={id:identity(),value:event.target.value};
    if(draftTimer===undefined)draftTimer=setTimeout(flushDraft,350);
  }
  function captureSend(event) {
    if (!recoveryEnabled || !onChat() || !event.isTrusted) return;
    const button=event.target?.closest?.(sendSelector);
    if (!button || button.disabled || button.getAttribute('aria-disabled')==='true' || !visible(button)) return;
    const field=findComposer();
    const shell=field?.closest('[data-testid="ChatV2MessageBox"],[data-testid="ChatComposer"],[data-testid="ChatMessageBox"],form');
    if (!shell?.contains(button) || !field.value.trim()) return;
    flushDraft();
    if (write('attempt',field.value)) refreshRecovery();
  }
  function captureEnter(event) {
    if (!recoveryEnabled || !onChat() || !event.isTrusted || event.isComposing ||
        event.key!=='Enter' || event.shiftKey || event.ctrlKey || event.altKey || event.metaKey ||
        !composer(event.target) || !event.target.value.trim()) return;
    // Native Enter behavior can be newline, so never label this as confirmed.
    if(write('draft',event.target.value)) refreshRecovery();
  }
  function scope(trigger) {
    if (onChat() && trigger.matches('button[aria-label="message-dropdown"]')) {
      const root=trigger.closest('div[id^="message-"]');
      if(!root?.id || root.querySelector('textarea,[contenteditable="true"]') ||
         root.querySelectorAll('button[aria-label="message-dropdown"]').length!==1) return null;
      return {root,id:root.id,selector:'button[aria-label="message-dropdown"]',
        choice:'button[data-testid="message-action-edit"],button[aria-label="Edit"]',label:'Edit message'};
    }
    if (isSaved() && trigger.matches('button[aria-label="EllipsisVertical-button"]')) {
      for(let node=trigger.parentElement,depth=0;node&&depth<8;node=node.parentElement,depth++){
        const links=node.querySelectorAll('a[href*="/chat/"]');
        if(links.length!==1 || node.querySelectorAll('button[aria-label="EllipsisVertical-button"]').length!==1) continue;
        try {
          const url=new URL(links[0].href,location.origin);
          if(url.origin!==location.origin||!/^\/chat\/[^/]+\/[^/]+\/?$/.test(url.pathname))continue;
          return {root:node,id:url.href,selector:'button[aria-label="EllipsisVertical-button"]',
            choice:'button[aria-label="Change Title"]',label:'Change title'};
        }catch(_){}
      }
    }
    return null;
  }
  async function edit(trigger,button) {
    if (busy || stopped || document.hidden) return;
    const initial=scope(trigger), href=location.href;
    if(!initial || !visible(trigger))return;
    const prior=new Set(document.querySelectorAll(initial.choice));
    // Existing visible menus make ownership ambiguous; leave them untouched.
    if(Array.from(prior).some(visible))return;
    const anchor=trigger.getBoundingClientRect();
    busy=true;
    try {
      trigger.click();
      for(let i=0;i<15;i++){
        if(stopped||document.hidden||location.href!==href||!button.isConnected)return;
        const live=initial.root.querySelector(initial.selector);
        const now=live&&scope(live);
        if(!now||now.id!==initial.id||now.root!==initial.root)return;
        const candidates=Array.from(document.querySelectorAll(initial.choice)).filter(el=>{
          if(prior.has(el)||!visible(el)||el.disabled||el.getAttribute('aria-disabled')==='true')return false;
          if(initial.root.contains(el))return true;
          // Portal fallback uses QoL's native menu and anchor checks.
          if(!el.closest('[role="menu"],div.absolute.w-max,[data-testid*="MessageMenu"],div[style*="box-shadow"]'))return false;
          const rect=el.getBoundingClientRect();
          return Math.abs(rect.top-anchor.top)<500&&Math.abs(rect.left-anchor.left)<500;
        });
        if(candidates.length===1){candidates[0].click();return;}
        if(candidates.length>1)return;
        await new Promise(resolve=>setTimeout(resolve,60));
      }
    } finally { busy=false; } // Native three-dot menu always remains accessible.
  }
  function decorate(trigger) {
    if(!editEnabled||controls.size>=250||!visible(trigger))return;
    const found=scope(trigger);
    if(!found||!trigger.parentElement||trigger.parentElement.querySelector(':scope > [data-ds-standalone-chat-edit]'))return;
    const b=createButton('✎',()=>void edit(trigger,b));
    b.dataset.dsStandaloneChatEdit='1';b.title=found.label;b.setAttribute('aria-label',found.label);
    trigger.insertAdjacentElement('beforebegin',b);controls.add(b);
  }
  function queue(node) {
    if(node instanceof Element&&!node.closest('['+own+']')&&pending.size<24)pending.add(node);
  }
  function flush() {
    timer=undefined;
    if(!isSaved()&&!onChat()){stop();return;}
    if(location.href!==currentRoute){refresh();return;}
    for(const b of controls)if(!b.isConnected)controls.delete(b);
    let budget=1000;
    for(const root of pending){
      if(!root.isConnected||budget<=0)continue;
      if(root.matches(triggerSelector))decorate(root);
      const walker=document.createTreeWalker(root,NodeFilter.SHOW_ELEMENT);
      let node=walker.nextNode();
      while(node&&budget-->0){if(node.matches(triggerSelector))decorate(node);node=walker.nextNode();}
    }
    pending.clear();renderRecovery();
  }
  function refresh() {
    if(!isSaved()&&!onChat()){stop();return;}
    if(currentRoute!==location.href){
      clearTimeout(draftTimer);draftTimer=undefined;pendingDraft=null;
      currentRoute=location.href;controls.forEach(b=>b.remove());controls.clear();clearPanel();
    }
    queue(document.body||document.documentElement);flush();
  }
  function stop() {
    if(stopped)return;stopped=true;observer?.disconnect();clearTimeout(timer);
    clearTimeout(draftTimer);draftTimer=undefined;pendingDraft=null;
    controls.forEach(b=>b.remove());controls.clear();pending.clear();clearPanel();
    document.removeEventListener('input',captureDraft,true);
    document.removeEventListener('click',captureSend,true);
    document.removeEventListener('keydown',captureEnter,true);
    window.removeEventListener('popstate',refresh);
    window.removeEventListener('pagehide',beforePageHide);
    delete window[key];
  }
  function start() {
    if(stopped||(!onChat()&&!isSaved())){stop();return;}
    if(!document.body)return;
    if(recoveryEnabled){
      document.addEventListener('input',captureDraft,true);
      document.addEventListener('click',captureSend,true);
      document.addEventListener('keydown',captureEnter,true);
    }
    refresh();
    observer=new MutationObserver(records=>{
      if(location.href!==currentRoute){refresh();return;}
      for(const record of records){
        if(pending.size>=24)break;
        for(const node of record.addedNodes){
          if(node instanceof Element&&!node.matches('['+own+']'))queue(node);
          if(pending.size>=24)break;
        }
      }
      if(pending.size&&timer===undefined)timer=setTimeout(flush,90);
    });
    observer.observe(document.body,{childList:true,subtree:true});
  }
  window[key]={refresh,stop};
  window.addEventListener('popstate',refresh);
  function beforePageHide(){flushDraft();stop();}
  window.addEventListener('pagehide',beforePageHide,{once:true});
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start,{once:true});
  else start();
})
''';
