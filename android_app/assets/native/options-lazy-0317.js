// Android: preserve the desktop's inert script declarations, with local sources.
(() => {
  window.__dsAndroidLoadOptionsScript = (script, path) => {
    const decl = [...document.querySelectorAll('script[data-ds-options-lazy][src]')]
      .find(el => el.getAttribute('src') === path);
    if (!decl) return path;
    const url = URL.createObjectURL(new Blob([decl.textContent], {type:'text/javascript'}));
    const timer=setTimeout(()=>URL.revokeObjectURL(url),15000);
    const release = () => {clearTimeout(timer);URL.revokeObjectURL(url);};
    script.addEventListener('load',release,{once:true});
    script.addEventListener('error',release,{once:true});
    return url;
  };
})();
