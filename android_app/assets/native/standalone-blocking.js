(function(config) {
  'use strict';
  if (window.top !== window || location.origin !== 'https://spicychat.ai') return;
  const mark = 'data-ds-standalone-blocked';
  const selector = '[data-testid="CharacterCard"],[data-testid^="DiscoverChatbotCardView-"][role="button"],a[data-testid^="DiscoverChatCardView-"]';
  const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
  const norm = v => String(v || '').normalize('NFKC').trim().toLowerCase();
  const ids = new Set([...(config.ids || []), ...(config.notInterested || [])].map(norm));
  const names = new Set((config.names || []).map(norm));
  const tags = new Set((config.tags || []).map(norm));
  const creators = new Set((config.creators || []).map(v => norm(v).replace(/^@+/, '')));
  const words = (config.words || []).map(norm).filter(Boolean);
  const route = () => location.pathname.replace(/^\/[a-z]{2}(?=\/)/i, '').replace(/\/$/, '');
  const listing = () => !/^\/(?:chat|chatbot|my-creations|settings|login|oauth)(?:\/|$)/i.test(route());
  const path = href => {
    try {
      const u = new URL(href, location.origin);
      if (u.origin !== location.origin) return [];
      return u.pathname.replace(/^\/[a-z]{2}(?=\/)/i, '').split('/').filter(Boolean);
    } catch (_) { return []; }
  };
  const bot = card => {
    const links = card.matches('a[href]') ? [card] : card.querySelectorAll('a[href]');
    const found = new Set();
    for (const a of links) {
      const p = path(a.getAttribute('href'));
      if (['chat','chatbot'].includes(p[0]) && uuid.test(p[1] || '')) found.add(p[1].toLowerCase());
    }
    return found.size === 1 ? [...found][0] : '';
  };
  const matches = card => {
    if (!listing()) return false;
    const id = bot(card);
    if (!id) return false;
    if (ids.has(id)) return true;
    const nameNode = card.querySelector('[data-testid^="Chatbot-"],[data-testid*="CharacterCardName"],a[aria-label^="chat-with-"][title]');
    const name = norm(nameNode?.getAttribute('title') || nameNode?.textContent);
    if (name && names.has(name)) return true;
    for (const link of card.querySelectorAll('a[href*="/creator/"]')) {
      const p = path(link.getAttribute('href'));
      if (p[0] === 'creator' && creators.has(norm(p[1]).replace(/^@+/,''))) return true;
    }
    for (const node of card.querySelectorAll('[data-testid*="Tag"] button,[data-testid*="Tags"] span,a[href*="/tag/"]')) {
      if (tags.has(norm(node.textContent))) return true;
    }
    const text = norm(card.textContent).slice(0, 12000);
    return words.some(word => text.includes(word));
  };
  const apply = card => {
    if (!card.isConnected) return;
    if (matches(card)) card.setAttribute(mark, config.dim ? 'dim' : 'hide');
    else card.removeAttribute(mark);
  };
  const install = () => {
    if (document.getElementById('ds-standalone-blocking-style')) return;
    const root = document.head || document.documentElement;
    if (!root) return;
    const style = document.createElement('style');
    style.id = 'ds-standalone-blocking-style';
    style.textContent = '[data-ds-standalone-blocked="hide"]{display:none!important}[data-ds-standalone-blocked="dim"]{opacity:.25!important}';
    root.appendChild(style);
    const pending = new Set();
    let queued = false;
    let lastRoute = route();
    const flush = () => {
      queued = false;
      const start = performance.now();
      let count = 0;
      for (const card of pending) {
        pending.delete(card); apply(card);
        if (++count >= 32 || performance.now() - start >= 5) break;
      }
      if (pending.size) schedule();
    };
    const schedule = () => {
      if (!queued && pending.size) { queued = true; requestAnimationFrame(flush); }
    };
    const collect = node => {
      if (!node || node.nodeType !== 1 || pending.size >= 1000) return;
      const parent = node.closest(selector);
      if (parent) pending.add(parent);
      for (const card of node.querySelectorAll(selector)) {
        if (pending.size >= 1000) break;
        pending.add(card);
      }
    };
    collect(document.documentElement);
    schedule();
    const observer = new MutationObserver(records => {
      if (route() !== lastRoute) {
        lastRoute = route();
        collect(document.documentElement);
      }
      for (const record of records.slice(0, 500)) {
        const target = record.target.nodeType === 1 ? record.target : record.target.parentElement;
        const parent = target?.closest(selector);
        if (parent && pending.size < 1000) pending.add(parent);
        for (const node of record.addedNodes) collect(node);
      }
      schedule();
    });
    observer.observe(document.documentElement, {subtree:true, childList:true, characterData:true});
    window.addEventListener('pagehide', () => { observer.disconnect(); pending.clear(); }, {once:true});
  };
  if (document.documentElement) install();
  else document.addEventListener('DOMContentLoaded', install, {once:true});
})
