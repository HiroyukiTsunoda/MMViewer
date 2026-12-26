'use strict';
(() => {
  const settings = JSON.parse(document.body.dataset.settings);
  const send = (kind, value) => window.webkit?.messageHandlers.viewer.postMessage({ kind, value, token:settings.token });
  const content = document.querySelector('#content').content;
  content.querySelectorAll('img').forEach(image => {
    const path = image.getAttribute('src') || '';
    image.removeAttribute('srcset');
    image.src = `mmviewer://image/${settings.token}?path=${encodeURIComponent(path)}`;
    image.addEventListener('error', () => {
      const label = document.createElement('span'); label.textContent = `[画像: ${image.alt || path}]`; image.replaceWith(label);
    }, { once:true });
  });
  document.querySelector('#document').append(content);
  const ids = new Set();
  document.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => {
    const base = heading.textContent.trim().toLowerCase().replace(/[^\p{L}\p{N}_\-\s]/gu, '').replace(/\s/g, '-');
    let id = base, index = 0; while (ids.has(id)) id = `${base}-${++index}`;
    heading.id = id; ids.add(id);
  });
  document.addEventListener('click', event => {
    const link = event.target.closest('a'); if (!link) return;
    event.preventDefault(); const target = link.getAttribute('href') || '';
    if (target.startsWith('#')) {
      try { document.getElementById(decodeURIComponent(target.slice(1)))?.scrollIntoView(); } catch (_) {}
    } else send('link', target);
  });
  let userScrolled = false, timer;
  addEventListener('wheel', () => { userScrolled = true; }, { passive:true });
  addEventListener('keydown', event => { if (['ArrowDown','ArrowUp','PageDown','PageUp','Home','End',' '].includes(event.key)) userScrolled = true; });
  addEventListener('pointerdown', () => { userScrolled = true; });
  addEventListener('scroll', () => {
    clearTimeout(timer); timer = setTimeout(() => send('scroll', scrollY / Math.max(1, document.documentElement.scrollHeight - innerHeight)), 120);
  }, { passive:true });
  function restore() {
    if (userScrolled) return;
    if (settings.fragment) document.getElementById(settings.fragment)?.scrollIntoView();
    else scrollTo(0, settings.scroll * Math.max(0, document.documentElement.scrollHeight - innerHeight));
  }
  requestAnimationFrame(restore);
  document.querySelectorAll('img').forEach(img => img.addEventListener('load', restore));
  const diagrams = [...document.querySelectorAll('pre > code.language-mermaid')];
  if (!diagrams.length) { document.documentElement.dataset.ready = 'true'; return; }
  const frame = document.createElement('iframe'); frame.id = 'mermaid-worker'; frame.title = 'Mermaid描画'; frame.setAttribute('aria-hidden', 'true'); frame.tabIndex = -1;
  let readyResolve, pending;
  const ready = new Promise(resolve => { readyResolve = resolve; });
  window.addEventListener('message', event => {
    if (event.source !== frame.contentWindow) return;
    const value = event.data;
    if (value.kind === 'engine' && value.message === 'ready') readyResolve();
    if (!pending) return;
    if (value.kind === 'diagram' && value.id === pending.id) { pending.resolve(value); pending = null; }
    if (value.kind === 'engine' && value.message.startsWith(`error\n${pending?.id}\n`)) { pending.reject(new Error(value.message.split('\n').slice(2).join('\n'))); pending = null; }
  });
  frame.src = 'mmviewer://assets/index.html'; document.body.append(frame);
  const timeout = (promise, milliseconds) => new Promise((resolve, reject) => {
    const id = setTimeout(() => reject(new Error('図の描画が30秒以内に完了しませんでした。')), milliseconds);
    promise.then(value => { clearTimeout(id); resolve(value); }, error => { clearTimeout(id); reject(error); });
  });
  (async () => {
    let engineFailure;
    try { await timeout(ready, 30000); } catch (error) { engineFailure = error; }
    for (let index = 0; index < diagrams.length; ++index) {
      const code = diagrams[index], source = code.textContent;
      const box = document.createElement('section'); box.className = 'diagram';
      const label = document.createElement('div'); label.className = 'diagram-label'; label.textContent = '図を描画しています…'; box.append(label); code.parentElement.replaceWith(box);
      try {
        if (engineFailure) throw engineFailure;
        if (new TextEncoder().encode(source).length > 1000000) throw new Error('1 MBを超える図は描画できません。');
        const id = String(index);
        const result = await timeout(new Promise((resolve, reject) => {
          pending = { id, resolve, reject }; frame.contentWindow.postMessage(`render\n${id}\n${settings.dark ? 'dark' : 'default'}\n${source}`, '*');
        }), 30000);
        const parsed = new DOMParser().parseFromString(result.svg, 'image/svg+xml');
        const svg = document.importNode(parsed.documentElement, true);
        // 同じ描画用IDを持つ図同士で、CSSと矢印の参照が混ざらないようにする。
        const elements = [svg, ...svg.querySelectorAll('*')];
        const identifiers = elements.filter(node => node.id).map(node => [node.id, `mm-${index}-${node.id}`]).sort((a, b) => b[0].length - a[0].length);
        const rename = value => identifiers.reduce((text, [oldID, newID]) => text.replaceAll(`#${oldID}`, `#${newID}`), value);
        for (const node of elements) {
          for (const attribute of [...node.attributes]) {
            if (attribute.name === 'id') node.setAttribute('id', `mm-${index}-${attribute.value}`);
            else node.setAttribute(attribute.name, rename(attribute.value));
          }
          if (node.localName === 'style') node.textContent = rename(node.textContent);
        }
        svg.querySelectorAll('script,foreignObject script').forEach(node => node.remove());
        svg.querySelectorAll('*').forEach(node => [...node.attributes].forEach(attribute => {
          if (/^on/i.test(attribute.name) || /^(?:xlink:)?href$/i.test(attribute.name) && !attribute.value.startsWith('#')) node.removeAttribute(attribute.name);
        }));
        svg.style.width = `${result.width}px`; svg.style.height = `${result.height}px`;
        label.replaceWith(svg); box.dataset.rendered = 'true';
      } catch (error) {
        pending = null; label.className = 'error'; label.textContent = error.message; box.dataset.error = 'true';
        if (error.message.includes('30秒')) { engineFailure = error; frame.remove(); }
      }
      const details = document.createElement('details'), summary = document.createElement('summary'), pre = document.createElement('pre');
      summary.textContent = 'Mermaidソース'; pre.textContent = source; details.append(summary, pre); box.append(details); restore();
      send('status', `図 ${index + 1} / ${diagrams.length}`);
    }
    frame.remove(); document.documentElement.dataset.ready = 'true'; restore();
  })();
})();
