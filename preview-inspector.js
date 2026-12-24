/* Visual inspection for the isolated preview. Never runs on the public storefront. */
(function (root) {
  'use strict';
  function mount(win, bridge, fields) {
    const doc = win.document;
    if (!bridge.isPreview(win.location.origin) || win.parent === win) return () => {};
    const byKey = new Map(fields.map(([key, label, selector]) => [key, {label, selector}]));
    const elements = new Map();
    const fieldKeys = new WeakMap();
    let enabled = false, selected = '', hovered = '', raf = 0;
    const savedTabs = new Map();
    const host = doc.createElement('div');
    host.setAttribute('aria-hidden', 'true');
    host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647;';
    const shadow = host.attachShadow({mode:'closed'});
    const style = doc.createElement('style');
    style.textContent = `
      .box{position:fixed;box-sizing:border-box;border:2px solid #2878d0;border-radius:4px;
        background:rgba(40,120,208,.08);pointer-events:none}
      .active{border-color:#7545b5;background:rgba(117,69,181,.09)}
      .tag{position:fixed;box-sizing:border-box;max-width:calc(100vw - 16px);padding:5px 9px;
        border-radius:5px;background:#18569a;color:white;font:600 12px/1.35 system-ui,sans-serif;
        box-shadow:0 2px 8px #0003;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
      .tag.active{background:#60339b}
    `;
    shadow.append(style);
    function overlay(active) {
      const box = doc.createElement('div'), tag = doc.createElement('div');
      box.className = active ? 'box active' : 'box';
      tag.className = active ? 'tag active' : 'tag';
      shadow.append(box, tag);
      return {box, tag};
    }
    const activeMark = overlay(true), hoverMark = overlay(false);
    doc.documentElement.append(host);
    const element = key => {
      const field = byKey.get(key);
      if (!field) return null;
      const cached = elements.get(key);
      if (cached?.isConnected) return cached;
      const next = doc.querySelector(field.selector);
      if (next) { elements.set(key,next); fieldKeys.set(next,key); }
      else elements.delete(key);
      return next;
    };
    const visible = el => Boolean(el && el.getClientRects().length &&
      win.getComputedStyle(el).visibility !== 'hidden');
    function keyAt(target) {
      if (!(target instanceof win.Element)) return '';
      for (let node = target; node instanceof win.Element; node = node.parentElement) {
        const key = fieldKeys.get(node);
        if (key && byKey.has(key)) return key;
      }
      // Resolve fields inserted after mount, such as the featured-product control.
      for (const [key] of byKey) {
        const el = element(key);
        if (el && (el === target || el.contains(target))) return key;
      }
      return '';
    }
    function paint(mark, key) {
      const el = element(key);
      if (!enabled || !visible(el)) { mark.box.hidden = mark.tag.hidden = true; return; }
      const r = el.getBoundingClientRect();
      if (r.bottom < 0 || r.top > win.innerHeight || r.right < 0 || r.left > win.innerWidth) {
        mark.box.hidden = mark.tag.hidden = true; return;
      }
      const left = Math.max(0, r.left - 3), top = Math.max(0, r.top - 3);
      const right = Math.min(win.innerWidth, r.right + 3), bottom = Math.min(win.innerHeight, r.bottom + 3);
      mark.box.hidden = mark.tag.hidden = false;
      Object.assign(mark.box.style,{left:left+'px',top:top+'px',width:Math.max(0,right-left)+'px',height:Math.max(0,bottom-top)+'px'});
      mark.tag.textContent = byKey.get(key).label;
      const width = mark.tag.offsetWidth, height = mark.tag.offsetHeight;
      mark.tag.style.left = Math.max(8, Math.min(left, win.innerWidth - width - 8)) + 'px';
      mark.tag.style.top = Math.max(4, top >= height + 5 ? top-height-4 : Math.min(bottom+4, win.innerHeight-height-4)) + 'px';
    }
    function render() {
      raf = 0;
      paint(activeMark, selected);
      paint(hoverMark, hovered && hovered !== selected ? hovered : '');
    }
    function schedule() { if (!raf) raf = win.requestAnimationFrame(render); }
    function tabs(on) {
      if (!on) {
        for (const [el, value] of savedTabs) {
          if (value === null) el.removeAttribute('tabindex'); else el.setAttribute('tabindex', value);
        }
        savedTabs.clear(); return;
      }
      for (const [el, value] of savedTabs) {
        if (el.isConnected) continue;
        if (value === null) el.removeAttribute('tabindex'); else el.setAttribute('tabindex',value);
        savedTabs.delete(el);
      }
      for (const [key] of byKey) {
        const el = element(key);
        if (el && !savedTabs.has(el)) {
          savedTabs.set(el, el.getAttribute('tabindex'));
          if (el.tabIndex < 0) el.tabIndex = 0;
        }
      }
    }
    function setMode(on) {
      enabled = on === true;
      hovered = '';
      tabs(enabled);
      schedule();
    }
    function select(key, scroll) {
      selected = byKey.has(key) ? key : '';
      const el = element(selected);
      if (scroll && enabled) {
        if (!visible(el)) {
          win.parent.postMessage({type:'tco:inspect-unavailable',field:selected},bridge.admin);
        } else {
          el.scrollIntoView({block:'center',inline:'nearest',
            behavior:win.matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'});
        }
      }
      schedule();
    }
    function choose(key) {
      if (!key) return;
      select(key, false);
      win.parent.postMessage({type:'tco:visual-select',field:key},bridge.admin);
    }
    function message(e) {
      if (!bridge.fromAdmin(e,win.parent,win.location.origin)) return;
      const d = e.data;
      if (!d || typeof d !== 'object') return;
      if (d.type === 'tco:inspect-mode') setMode(d.enabled);
      if (d.type === 'tco:inspect-focus' && enabled && byKey.has(d.field)) select(d.field,true);
      if (d.type === 'tco:visual-state') { tabs(enabled); schedule(); }
    }
    function pointer(e) {
      if (!enabled || e.pointerType === 'touch') return;
      const key = keyAt(e.target);
      if (key !== hovered) { hovered = key; schedule(); }
    }
    function click(e) {
      if (!enabled) return;
      const key = keyAt(e.target);
      if (key || e.target.closest?.('a,button')) {
        e.preventDefault(); e.stopPropagation();
        if (key) choose(key);
      }
    }
    function keydown(e) {
      if (!enabled || !['Enter',' '].includes(e.key)) return;
      const key = keyAt(e.target);
      if (key) { e.preventDefault(); e.stopPropagation(); choose(key); }
    }
    function focus(e) { if (enabled) { hovered = keyAt(e.target); schedule(); } }
    function leave(e) {
      const current = element(hovered);
      if (current && e?.relatedTarget instanceof win.Node && current.contains(e.relatedTarget)) return;
      hovered = '';
      schedule();
    }
    win.addEventListener('message',message);
    win.addEventListener('resize',schedule);
    win.addEventListener('scroll',schedule,true);
    doc.addEventListener('pointerover',pointer,true);
    doc.addEventListener('pointerout',leave,true);
    doc.addEventListener('click',click,true);
    doc.addEventListener('keydown',keydown,true);
    doc.addEventListener('focusin',focus,true);
    schedule();
    return () => {
      setMode(false);
      win.removeEventListener('message',message); win.removeEventListener('resize',schedule);
      win.removeEventListener('scroll',schedule,true);
      doc.removeEventListener('pointerover',pointer,true); doc.removeEventListener('pointerout',leave,true);
      doc.removeEventListener('click',click,true); doc.removeEventListener('keydown',keydown,true);
      doc.removeEventListener('focusin',focus,true);
      if (raf) win.cancelAnimationFrame(raf);
      host.remove();
    };
  }
  if (typeof module === 'object' && module.exports) module.exports = {mount};
  else root.TimelessPreviewInspector = {mount};
})(globalThis);
