const sniffChannelName = 'SniffChannel';

/// Mirrors engine `scan_media_urls` / injected JS `scanMediaUrls` for unit tests.
List<String> scanMediaUrls(String text, String pageOrigin) {
  final links = RegExp(
    r'''["']([^\s"'<>]+\.(?:m3u8|mp4|webm)(?:[?#][^\s"'<>]*)?)["']|https?://[^\s"'<>]+''',
    caseSensitive: false,
  );
  final media = RegExp(r'\.(?:m3u8|mp4|webm)$', caseSensitive: false);
  final urls = <String>{};
  final base = Uri.tryParse(pageOrigin);
  if (base == null) return [];
  for (final match in links.allMatches(text)) {
    final ref = Uri.tryParse((match[1] ?? match[0]!).replaceAll('&amp;', '&'));
    if (ref == null) continue;
    final uri = base.resolveUri(ref);
    if ((uri.scheme == 'http' || uri.scheme == 'https') &&
        media.hasMatch(uri.path)) {
      urls.add(uri.toString());
    }
  }
  return urls.toList();
}

String sniffScriptForNavigation(int navigationId) =>
    '(function(navigationId){$sniffScript})($navigationId);';

const sniffScript = r'''
(function() {
  if (window.__vsSniffHooked) return;
  window.__vsSniffHooked = true;
  const href = (u) => {
    try {
      if (typeof u === 'string') return u;
      if (u && typeof u.url === 'string') return u.url;
    } catch (e) {}
    return String(u);
  };
  const scanMediaUrls = (text, origin) => {
    const urls = [];
    const seen = new Set();
    const add = (url) => {
      if (url && !seen.has(url)) {
        seen.add(url);
        urls.push(url);
      }
    };
    try {
      const links = /["']([^\s"'<>]+\.(?:m3u8|mp4|webm)(?:[?#][^\s"'<>]*)?)["']|https?:\/\/[^\s"'<>]+/gi;
      let m;
      while ((m = links.exec(text)) !== null) {
        try {
          const url = new URL((m[1] || m[0]).replace(/&amp;/g, '&'), origin);
          if (/\.(?:m3u8|mp4|webm)$/i.test(url.pathname)) add(url.href);
        } catch (e) {}
      }
    } catch (e) {}
    return urls;
  };
  function hookRequests(win, post, pageOrigin) {
    const postScanned = (text, origin) => {
      for (const url of scanMediaUrls(text, origin)) {
        post(url, '');
      }
    };
    const origFetch = win.fetch;
    win.fetch = function() {
      try { post(arguments[0], ''); } catch (e) {}
      const p = origFetch.apply(this, arguments);
      try {
        if (p && typeof p.then === 'function') {
          return p.then(function(response) {
            try {
              if (/^(video|audio|image)\//i.test(response.headers.get('content-type') || '')) return response;
              response.clone().text().then(function(text) {
                postScanned(text, pageOrigin());
              }).catch(function() {});
            } catch (e) {}
            return response;
          });
        }
      } catch (e) {}
      return p;
    };
    const origOpen = win.XMLHttpRequest.prototype.open;
    win.XMLHttpRequest.prototype.open = function(method, url) {
      try { post(url, ''); } catch (e) {}
      return origOpen.apply(this, arguments);
    };
    const origSend = win.XMLHttpRequest.prototype.send;
    win.XMLHttpRequest.prototype.send = function() {
      try {
        this.addEventListener('load', function() {
          try {
            const text = (this.responseText || '').slice(0, 524288);
            postScanned(text, pageOrigin());
          } catch (e) {}
        }, {once: true});
      } catch (e) {}
      return origSend.apply(this, arguments);
    };
    const proto = win.HTMLMediaElement && win.HTMLMediaElement.prototype;
    if (proto) {
      const desc = Object.getOwnPropertyDescriptor(proto, 'src');
      if (desc && desc.set && desc.configurable) {
        Object.defineProperty(proto, 'src', {
          configurable: true,
          enumerable: desc.enumerable,
          get: desc.get,
          set: function(v) {
            desc.set.call(this, v);
            post(this.getAttribute('src'), this.type, this);
          }
        });
      }
    }
  }

  // Content documents change on navigation, even when the iframe stays put.
  const documents = new WeakSet();
  const frames = new WeakSet();
  const watchFrame = (frame) => {
    const attach = () => {
      try {
        if (frame.contentDocument) install(frame.contentDocument);
      } catch (e) {} // A sandboxed or cross-origin document is inaccessible.
    };
    if (!frames.has(frame)) {
      frames.add(frame);
      frame.addEventListener('load', attach);
    }
    attach();
  };

  function install(doc) {
    const win = doc.defaultView;
    if (!win || documents.has(doc)) return;
    documents.add(doc);
    const pageOrigin = () => doc.baseURI;
    const lastSource = new WeakMap();
    const post = (value, mime, element) => {
      try {
        if (value == null) return;
        const raw = href(value).trim();
        if (!raw || win.document !== doc) return;
        const url = new URL(raw, pageOrigin());
        if (url.protocol !== 'http:' && url.protocol !== 'https:') return;
        if (element && lastSource.get(element) === url.href) return;
        SniffChannel.postMessage(JSON.stringify({
          url: url.href, mime: mime || '', is_main_frame: false, element: !!element,
          navigation: typeof navigationId === 'number' ? navigationId : null,
          page: window.location.href
        }));
        if (element) lastSource.set(element, url.href);
      } catch (e) {}
    };

    const inspect = (node) => {
      if (node.localName === 'iframe') {
        watchFrame(node);
        return;
      }
      post(node.getAttribute('src') || node.currentSrc, node.type, node);
    };
    const selector = 'video, video source[src], iframe';
    const scan = (root) => {
      if (root.nodeType === 1 && root.matches(selector)) inspect(root);
      for (const node of root.querySelectorAll(selector)) inspect(node);
    };
    const observer = new MutationObserver((records) => {
      for (const record of records) {
        if (record.type === 'attributes') {
          if (record.target.matches('video[src], video source[src]')) inspect(record.target);
        } else {
          for (const node of record.addedNodes) {
            if (node.nodeType === 1 && node.isConnected) scan(node);
          }
        }
      }
    });
    observer.observe(doc, {subtree: true, childList: true, attributeFilter: ['src']});
    const onMedia = (event) => {
      if (event.target.localName === 'video') inspect(event.target);
    };
    doc.addEventListener('loadstart', onMedia, true);
    doc.addEventListener('loadedmetadata', onMedia, true);
    scan(doc);
    hookRequests(win, post, pageOrigin);

    // A player can start fetching its playlist before the frame's load event.
    // Only replay earlier requests. The hooks above handle later ones.
    const installedAt = win.performance.now();
    const replay = (entries) => {
      for (const entry of entries) {
        if (entry.startTime > installedAt) continue;
        if (entry.initiatorType !== 'fetch' && entry.initiatorType !== 'xmlhttprequest') continue;
        if (/\.(?:m3u8|mp4|webm)$/i.test(new URL(entry.name, doc.baseURI).pathname)) {
          post(entry.name, '');
        }
      }
    };
    try {
      const timing = new win.PerformanceObserver((list) => replay(list.getEntries()));
      timing.observe({type: 'resource', buffered: true});
    } catch (e) {
      replay(win.performance.getEntriesByType('resource'));
    }
  }
  install(document);
})();
''';
