(function (root, factory) {
  const bridge = factory();
  if (typeof module === 'object' && module.exports) module.exports = bridge;
  else root.TimelessPreviewBridge = bridge.create(root.TIMELESS_PREVIEW_SETTINGS);
})(globalThis, function () {
  'use strict';
  function origin(value) {
    if (typeof value !== 'string' || !value) return null;
    try {
      const url = new URL(value);
      const local = ['localhost', '127.0.0.1'].includes(url.hostname);
      if ((url.protocol !== 'https:' && !(local && url.protocol === 'http:')) ||
          url.origin !== value || url.username || url.password) return null;
      return url.origin;
    } catch { return null; }
  }
  function create(settings) {
    const admin = origin(settings?.adminOrigin);
    const preview = origin(settings?.previewOrigin);
    const configured = Boolean(admin && preview && admin !== preview);
    const isAdmin = current => configured && current === admin;
    const isPreview = current => configured && current === preview;
    const fromPreview = (event, frameWindow, current) =>
      isAdmin(current) && Boolean(frameWindow) && event.origin === preview && event.source === frameWindow;
    const fromAdmin = (event, parentWindow, current) =>
      isPreview(current) && Boolean(parentWindow) && event.origin === admin && event.source === parentWindow;
    function bindPreviewActivity(win) {
      if (!isPreview(win.location.origin) || win.parent === win) return;
      let last = -Infinity;
      const send = event => {
        if (!event.isTrusted) return;
        const now = Date.now();
        if (now - last < 2000) return;
        last = now;
        win.parent.postMessage({type:'tco:activity'}, admin);
      };
      for (const type of ['pointerdown', 'keydown', 'scroll', 'touchstart'])
        win.document.addEventListener(type, send, {capture:true, passive:true});
    }
    return Object.freeze({configured, admin, preview, isAdmin, isPreview, fromPreview, fromAdmin, bindPreviewActivity});
  }
  return {origin, create};
});
