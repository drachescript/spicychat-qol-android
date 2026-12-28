/// Adapted from QoL content/my-chatbot-card-shortcuts.js. This opt-in
/// feature is scoped to the owner's My Creations chatbot cards. No network
/// requests, private bridge, global history wrappers or periodic polling.
const standaloneMyChatbotEditScript = r'''
(() => {
  const route = () => window.top === window &&
    location.protocol === 'https:' && location.hostname === 'spicychat.ai' &&
    location.pathname.replace(/^\/[a-z]{2}(?=\/)/i, '').replace(/\/+$/, '') === '/my-creations/chatbots';
  const key = '__dsStandaloneMyChatbotEdit';
  if (window[key]) {
    if (!route()) window[key].stop();
    return;
  }
  if (!route()) return;
  const cls = 'ds-standalone-my-chatbot-edit';
  const styleId = cls + '-style';
  const links = new Set();
  const pending = new Set();
  let observer, timer, stopped = false;
  const maxLinks = 250;
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

  function stop() {
    if (stopped) return;
    stopped = true;
    observer?.disconnect();
    clearTimeout(timer);
    pending.clear();
    links.forEach(link => link.remove());
    links.clear();
    document.getElementById(styleId)?.remove();
    window.removeEventListener('pagehide', stop);
    window.removeEventListener('popstate', checkRoute);
    delete window[key];
  }
  function checkRoute() { if (!route()) stop(); }
  window[key] = {stop};
  window.addEventListener('pagehide', stop, {once:true});
  window.addEventListener('popstate', checkRoute);

  function findCard(node) {
    for (let depth = 0; node instanceof Element && depth < 10; depth++, node = node.parentElement) {
      if (node.classList.contains('group') && node.classList.contains('rounded-xl') &&
          node.querySelector('svg.lucide-ellipsis-vertical')) return node;
    }
    return null;
  }
  function botId(card) {
    for (const anchor of card.querySelectorAll("a[href*='/chat/']")) {
      try {
        const url = new URL(anchor.getAttribute('href'), location.origin);
        if (url.origin !== location.origin) continue;
        const match = url.pathname.match(/^\/chat\/([^/]+)(?:\/|$)/i);
        if (match && uuid.test(match[1])) return match[1].toLowerCase();
      } catch (_) {}
    }
    return '';
  }
  function applyCard(card) {
    if (!card || !card.isConnected || !route()) return;
    const id = botId(card);
    const creator = card.querySelector("a[aria-label='creator'][href*='/creator/'], a[href*='/creator/']");
    const previous = card.querySelector('.' + cls);
    if (!id || !creator || !creator.parentElement) {
      if (previous) { links.delete(previous); previous.remove(); }
      return;
    }
    if (previous?.dataset.chatbotId === id && previous.parentElement === creator.parentElement) return;
    if (previous) { links.delete(previous); previous.remove(); }
    if (links.size >= maxLinks) return;
    const link = document.createElement('a');
    link.className = cls;
    link.dataset.chatbotId = id;
    link.href = '/chatbot/edit/' + encodeURIComponent(id);
    link.title = 'Edit chatbot';
    link.setAttribute('aria-label', 'Edit chatbot');
    link.textContent = '✎';
    // Preserve normal anchor navigation while preventing a parent card click.
    link.addEventListener('click', event => event.stopPropagation());
    creator.insertAdjacentElement('afterend', link);
    links.add(link);
  }
  function scan(root, budget) {
    if (!(root instanceof Element) || !root.isConnected) return;
    applyCard(findCard(root));
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
    let node = root;
    while (node && budget.remaining-- > 0) {
      if (node.classList.contains('group') && node.classList.contains('rounded-xl') &&
          node.querySelector('svg.lucide-ellipsis-vertical')) applyCard(node);
      node = walker.nextNode();
    }
  }
  function flush() {
    timer = undefined;
    if (!route()) { stop(); return; }
    for (const link of links) if (!link.isConnected) links.delete(link);
    const roots = Array.from(pending);
    pending.clear();
    const budget = {remaining: 4000};
    for (const root of roots) {
      if (budget.remaining <= 0) break;
      scan(root, budget);
    }
  }
  function queue(node) {
    if (node instanceof Element && !node.closest('.' + cls) && pending.size < 24) pending.add(node);
  }
  function start() {
    if (stopped || !route()) { stop(); return; }
    if (!document.documentElement) return;
    if (!document.getElementById(styleId)) {
      const style = document.createElement('style');
      style.id = styleId;
      style.textContent = '.' + cls + '{display:inline-flex;align-items:center;justify-content:center;min-width:24px;min-height:24px;font-size:18px;color:inherit;text-decoration:none;border-radius:5px;opacity:.85}';
      document.documentElement.appendChild(style);
    }
    queue(document.body || document.documentElement);
    flush();
    observer = new MutationObserver(records => {
      if (!route()) { stop(); return; }
      for (const record of records) {
        if (pending.size >= 24) break;
        let nativeChange = false;
        for (const node of record.addedNodes) {
          if (node instanceof Element && !node.matches('.' + cls + ',#' + styleId)) {
            queue(node); nativeChange = true;
          }
          if (pending.size >= 24) break;
        }
        for (const node of record.removedNodes) {
          if (node instanceof Element && !node.matches('.' + cls + ',#' + styleId)) {
            nativeChange = true; break;
          }
        }
        if (nativeChange) {
          const card = findCard(record.target);
          if (card) queue(card);
        }
      }
      if (pending.size && timer === undefined) timer = setTimeout(flush, 90);
    });
    observer.observe(document.documentElement, {childList:true, subtree:true});
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, {once:true});
  else start();
})();
''';
