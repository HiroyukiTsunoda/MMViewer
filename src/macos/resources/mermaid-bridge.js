'use strict';
// Windows版と同じ公式エンジンを、WebKitのローカルフレームで使用する。
window.chrome = { webview: {
  addEventListener(kind, receive) {
    window.addEventListener('message', event => {
      if (event.source === parent && typeof event.data === 'string') receive({ data:event.data });
    });
  },
  postMessage(message) {
    const [kind, id, width, height] = message.split('\n');
    if (kind === 'size') {
      const svg = document.querySelector('#diagram svg');
      parent.postMessage({ kind:'diagram', id, width:Number(width), height:Number(height), svg:svg.outerHTML }, '*');
    } else parent.postMessage({ kind:'engine', message }, '*');
  }
}};
