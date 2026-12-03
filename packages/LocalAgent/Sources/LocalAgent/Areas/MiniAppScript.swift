import Foundation

enum LocalAgentMiniAppScript {
    static let core = #"""
const A = window.__tgAgent || (window.__tgAgent = { els: [null] });
const ROLES = new Set(['button', 'link', 'tab', 'checkbox', 'radio', 'switch', 'menuitem', 'menuitemcheckbox', 'menuitemradio', 'option', 'slider', 'textbox', 'combobox', 'searchbox', 'spinbutton', 'treeitem']);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function clean(text, limit) {
  text = String(text || '').replace(/\s+/g, ' ').trim();
  return text.length > limit ? text.slice(0, limit - 1) + '…' : text;
}

function secret(el) {
  const type = String(el.type || '').toLowerCase();
  const auto = String(el.autocomplete || '').toLowerCase();
  return type === 'password' || auto.indexOf('cc-') === 0 || auto === 'one-time-code' || auto.indexOf('password') >= 0;
}

function roleOf(el, style) {
  const tag = el.tagName.toLowerCase();
  const aria = String(el.getAttribute('role') || '').toLowerCase();
  if (ROLES.has(aria)) return aria;
  if (tag === 'a' && el.hasAttribute('href')) return 'link';
  if (tag === 'button' || tag === 'summary') return 'button';
  if (tag === 'select') return 'select';
  if (tag === 'textarea') return 'textbox';
  if (tag === 'input') {
    const type = String(el.type || 'text').toLowerCase();
    if (type === 'hidden') return null;
    if (['button', 'submit', 'reset', 'image'].indexOf(type) >= 0) return 'button';
    if (type === 'checkbox' || type === 'radio') return type;
    if (type === 'range') return 'slider';
    return 'textbox';
  }
  if (el.isContentEditable && !(el.parentElement && el.parentElement.isContentEditable)) return 'textbox';
  if (el.hasAttribute('onclick') || typeof el.onclick === 'function') return 'button';
  const tabIndex = el.getAttribute('tabindex');
  if (tabIndex !== null && parseInt(tabIndex, 10) >= 0 && tag !== 'body' && tag !== 'html') return 'button';
  if (style.cursor === 'pointer') {
    const parent = el.parentElement;
    if (!parent || getComputedStyle(parent).cursor !== 'pointer') return 'button';
  }
  return null;
}

function labelOf(el) {
  const direct = el.getAttribute('aria-label') || el.getAttribute('alt') || el.getAttribute('title');
  if (direct) return clean(direct, 80);
  const tag = el.tagName.toLowerCase();
  if (tag === 'input' || tag === 'textarea' || tag === 'select') {
    if (el.id) {
      const label = el.ownerDocument.querySelector('label[for="' + CSS.escape(el.id) + '"]');
      if (label) return clean(label.innerText, 80);
    }
    const wrapping = el.closest('label');
    if (wrapping) return clean(wrapping.innerText, 80);
    if (tag === 'input' && ['button', 'submit', 'reset'].indexOf(String(el.type).toLowerCase()) >= 0) return clean(el.value, 80);
    return clean(el.placeholder || el.name || '', 80);
  }
  const text = clean(el.innerText || el.textContent, 80);
  if (text) return text;
  const inner = el.querySelector('img[alt], [aria-label], [title]');
  return inner ? clean(inner.getAttribute('alt') || inner.getAttribute('aria-label') || inner.getAttribute('title'), 80) : '';
}

function snapshot(limit) {
  A.els = [null];
  const vw = window.innerWidth, vh = window.innerHeight;
  const lines = [];
  let size = 0, truncated = false, count = 0;
  const push = (line) => {
    if (size > limit) { truncated = true; return; }
    if (lines.length && lines[lines.length - 1] === line) return;
    lines.push(line);
    size += line.length + 1;
  };
  const walk = (node, quiet, depth) => {
    if (depth > 80) return;
    for (let child = node.firstChild; child; child = child.nextSibling) {
      if (child.nodeType === 3) {
        if (quiet) continue;
        const text = clean(child.nodeValue, 300);
        if (!text || !child.parentElement) continue;
        const rect = child.parentElement.getBoundingClientRect();
        if (rect.width >= 1 && rect.height >= 1) push(text);
        continue;
      }
      if (child.nodeType !== 1) continue;
      const tag = child.tagName.toLowerCase();
      if (['script', 'style', 'noscript', 'template', 'head', 'meta', 'link'].indexOf(tag) >= 0) continue;
      const style = getComputedStyle(child);
      if (style.display === 'none' || style.visibility === 'hidden') continue;
      const rect = child.getBoundingClientRect();
      const visible = rect.width >= 1 && rect.height >= 1 && parseFloat(style.opacity) > 0;
      const offscreen = rect.bottom <= 0 || rect.top >= vh || rect.right <= 0 || rect.left >= vw;
      const role = visible ? roleOf(child, style) : null;
      if (role) {
        const ref = A.els.length;
        A.els.push(child);
        count += 1;
        let line = '[' + ref + ' ' + role;
        const label = labelOf(child);
        if (label) line += ' "' + label + '"';
        if (tag === 'input' || tag === 'textarea' || tag === 'select' || role === 'textbox') {
          if (child.type === 'checkbox' || child.type === 'radio') {
            line += child.checked ? ' checked' : ' unchecked';
          } else if (secret(child)) {
            line += ' secret';
          } else if (tag === 'select') {
            const option = child.options[child.selectedIndex];
            line += ' = "' + clean(option ? option.text : '', 60) + '" options: ' + Array.from(child.options).slice(0, 25).map((o) => clean(o.text, 40)).join(' | ');
          } else {
            const value = child.isContentEditable ? child.innerText : child.value;
            if (value) line += ' = "' + clean(value, 120) + '"';
          }
        }
        const ariaChecked = child.getAttribute('aria-checked');
        if (ariaChecked !== null) line += ariaChecked === 'true' ? ' checked' : ' unchecked';
        if (child.getAttribute('aria-selected') === 'true' || child.getAttribute('aria-current')) line += ' selected';
        if (child.disabled || child.getAttribute('aria-disabled') === 'true') line += ' disabled';
        if (offscreen) line += ' offscreen';
        push(line + ']');
        if (role !== 'textbox' && role !== 'select') walk(child, true, depth + 1);
        continue;
      }
      if (visible && tag === 'canvas' && rect.width * rect.height > 20000) {
        push('[canvas ' + Math.round(rect.width) + 'x' + Math.round(rect.height) + ' at ' + Math.round(rect.left) + ',' + Math.round(rect.top) + ': click it with x and y]');
        continue;
      }
      if (visible && !quiet && tag === 'img' && child.alt) push('[image "' + clean(child.alt, 80) + '"]');
      if (child.shadowRoot) walk(child.shadowRoot, quiet, depth + 1);
      if (tag === 'iframe') {
        try { if (child.contentDocument && child.contentDocument.body) walk(child.contentDocument.body, quiet, depth + 1); } catch (e) {}
        continue;
      }
      walk(child, quiet, depth + 1);
    }
  };
  if (document.body) walk(document.body, false, 0);
  const scroller = mainScroller();
  return {
    title: document.title,
    url: location.href,
    viewport: vw + 'x' + vh,
    scroll: scroller ? { top: Math.round(scroller.scrollTop), height: scroller.scrollHeight, visible: scroller.clientHeight } : null,
    elements: count,
    truncated: truncated,
    page: lines.join('\n')
  };
}

function element(ref) {
  const el = A.els[ref];
  if (!el || !el.isConnected) throw new Error('Element ' + ref + ' is gone. Call mini_app_read again for fresh refs.');
  return el;
}

function find(text) {
  if (A.els.length <= 1) snapshot(1e9);
  const wanted = clean(text, 200).toLowerCase();
  const candidates = A.els.slice(1).filter((el) => el && el.isConnected);
  return candidates.find((el) => labelOf(el).toLowerCase() === wanted) || candidates.find((el) => labelOf(el).toLowerCase().indexOf(wanted) >= 0) || null;
}

function scrollable(el) {
  const style = getComputedStyle(el);
  return /(auto|scroll|overlay)/.test(style.overflowY) && el.scrollHeight > el.clientHeight + 4;
}

function mainScroller(from) {
  for (let el = from; el; el = el.parentElement) {
    if (scrollable(el)) return el;
  }
  const root = document.scrollingElement || document.documentElement;
  if (root && root.scrollHeight > root.clientHeight + 4) return root;
  let best = null, area = 0;
  document.querySelectorAll('body *').forEach((el) => {
    if (!scrollable(el)) return;
    const rect = el.getBoundingClientRect();
    const size = rect.width * rect.height;
    if (size > area) { best = el; area = size; }
  });
  return best || root;
}

function fire(target, x, y) {
  const base = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, screenX: x, screenY: y, button: 0 };
  const pointer = Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true }, base);
  target.dispatchEvent(new PointerEvent('pointerover', pointer));
  target.dispatchEvent(new MouseEvent('mouseover', base));
  target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ buttons: 1 }, pointer)));
  target.dispatchEvent(new MouseEvent('mousedown', Object.assign({ buttons: 1 }, base)));
  if (typeof target.focus === 'function') target.focus({ preventScroll: true });
  target.dispatchEvent(new PointerEvent('pointerup', pointer));
  target.dispatchEvent(new MouseEvent('mouseup', base));
  target.dispatchEvent(new MouseEvent('click', Object.assign({ detail: 1 }, base)));
}

async function click(el) {
  el.scrollIntoView({ block: 'center', inline: 'center' });
  await sleep(60);
  const rect = el.getBoundingClientRect();
  const x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
  const hit = el.ownerDocument.elementFromPoint(x, y);
  fire(hit && el.contains(hit) ? hit : el, x, y);
}

function type(el, text, clear, submit) {
  if (secret(el)) throw new Error('This field is for a password or payment detail. The user types it themselves.');
  el.focus();
  if (el.tagName === 'SELECT') {
    const wanted = String(text).toLowerCase();
    const option = Array.from(el.options).find((o) => o.text.toLowerCase() === wanted || o.value.toLowerCase() === wanted) || Array.from(el.options).find((o) => o.text.toLowerCase().indexOf(wanted) >= 0);
    if (!option) throw new Error('No option "' + text + '" in this list.');
    el.value = option.value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return;
  }
  if (el.isContentEditable) {
    if (clear) document.execCommand('selectAll', false);
    document.execCommand('insertText', false, text);
  } else {
    const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    setter.call(el, (clear ? '' : el.value) + text);
    el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  if (submit) {
    const key = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true };
    const proceed = el.dispatchEvent(new KeyboardEvent('keydown', key));
    el.dispatchEvent(new KeyboardEvent('keypress', key));
    el.dispatchEvent(new KeyboardEvent('keyup', key));
    if (proceed && el.form) {
      if (typeof el.form.requestSubmit === 'function') el.form.requestSubmit(); else el.form.submit();
    }
  }
}

function scroll(el, direction) {
  const scroller = mainScroller(el);
  if (!scroller) return false;
  const before = scroller.scrollTop;
  const step = Math.max(80, Math.round(scroller.clientHeight * 0.8));
  if (direction === 'top') scroller.scrollTop = 0;
  else if (direction === 'bottom') scroller.scrollTop = scroller.scrollHeight;
  else scroller.scrollTop = before + (direction === 'up' ? -step : step);
  return scroller.scrollTop !== before;
}
"""#

    static let read = core + "\nreturn JSON.stringify(snapshot(limit));"

    static let click = core + #"""

let el = null;
if (typeof x === 'number' && typeof y === 'number') {
  el = document.elementFromPoint(x, y);
  if (!el) throw new Error('Nothing is at ' + x + ',' + y + '.');
  fire(el, x, y);
} else {
  el = ref ? element(ref) : find(text);
  if (!el) throw new Error('No element matches "' + text + '". Call mini_app_read to see what is on the page.');
  await click(el);
}
const clicked = clean(labelOf(el), 80);
await sleep(wait);
return JSON.stringify({ clicked: clicked, after: snapshot(limit) });
"""#

    static let label = core + #"""

let el = null;
if (typeof x === 'number' && typeof y === 'number') el = document.elementFromPoint(x, y);
else el = ref ? A.els[ref] : find(text);
return JSON.stringify(el && el.isConnected ? { label: labelOf(el), role: roleOf(el, getComputedStyle(el)) } : null);
"""#

    static let type = core + #"""

const el = ref ? element(ref) : find(label);
if (!el) throw new Error('No field matches "' + label + '". Call mini_app_read to see the fields.');
type(el, text, clear, submit);
await sleep(wait);
return JSON.stringify({ typed: clean(labelOf(el), 80), after: snapshot(limit) });
"""#

    static let scroll = core + #"""

const moved = scroll(ref ? element(ref) : null, direction);
await sleep(wait);
return JSON.stringify({ moved: moved, after: snapshot(limit) });
"""#

    static func custom(_ script: String) -> String {
        return "const __agentResult = await (async () => {\n" + script + "\n})();\nreturn JSON.stringify(__agentResult === undefined ? null : __agentResult);"
    }
}
