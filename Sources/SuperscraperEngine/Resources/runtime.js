// Superscraper runtime — injected into every extraction context as the global `SS`.
// Extractors (static or dynamic) are async function bodies with `{dom, url, html}` (static) or
// `{url}` (dynamic; use `document`) in scope and must `return` an ExtractOutput.
// This file ships with the engine (not the rules bundle); keep it backward compatible.
(function (global) {
  'use strict';
  if (global.SS && global.SS.__version) return;
  const SS = { __version: 1 };

  // ---------------------------------------------------------------- outputs
  SS.success = (items) => ({ state: 'success', items: Array.isArray(items) ? items : [items] });
  SS.failure = (error) => ({ state: 'failure', error: error == null ? undefined : String(error) });
  SS.needsSignIn = () => ({ state: 'needs_sign_in' });
  SS.loading = () => ({ state: 'loading_or_unknown' });
  SS.follow = (url) => ({ state: 'follow', url });
  SS.article = (a) => Object.assign({ kind: 'article' }, a);
  SS.listing = (items, extra) => Object.assign({ kind: 'listing', items }, extra || {});
  SS.comments = (comments, extra) => Object.assign({ kind: 'comments', comments }, extra || {});

  // ---------------------------------------------------------------- strings
  SS.ws = (s) => (s == null ? '' : String(s)).replace(/\s+/g, ' ').trim();
  SS.text = (el) => (el ? SS.ws(el.textContent) : '');
  SS.attr = (el, name) => (el && el.getAttribute ? el.getAttribute(name) : null);
  SS.q = (root, sel) => (root ? root.querySelector(sel) : null);
  SS.qa = (root, sel) => (root ? Array.from(root.querySelectorAll(sel)) : []);
  SS.qText = (root, sel) => SS.text(SS.q(root, sel));

  SS.absUrl = function (href, base) {
    if (!href) return null;
    href = String(href).trim();
    if (!href || href.startsWith('javascript:') || href.startsWith('data:text')) return null;
    try { return new URL(href, base || SS.__baseUrl || (typeof location !== 'undefined' ? location.href : undefined)).href; } catch (e) { return null; }
  };
  SS.host = function (url) { try { return new URL(url).hostname.replace(/^www\./, ''); } catch (e) { return ''; } };

  SS.parseCount = function (s) {
    if (s == null) return undefined;
    if (typeof s === 'number') return Math.round(s);
    const m = String(s).replace(/,/g, '').match(/(-?\d+(?:\.\d+)?)\s*([kKmM])?/);
    if (!m) return undefined;
    let n = parseFloat(m[1]);
    if (m[2]) n *= m[2].toLowerCase() === 'k' ? 1e3 : 1e6;
    return Math.round(n);
  };

  /// Strip a trailing " - Site" / " | Site" / " — Site" suffix from a title.
  SS.cleanTitle = function (title, siteNames) {
    let t = SS.ws(title);
    const names = ([]).concat(siteNames || []).filter(Boolean);
    for (const n of names) {
      const re = new RegExp('\\s*[\\-–—|:•·]\\s*' + n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*$', 'i');
      t = t.replace(re, '');
      const re2 = new RegExp('^' + n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*[\\-–—|:•·]\\s*', 'i');
      t = t.replace(re2, '');
    }
    return t;
  };

  SS.dedupe = function (items, key) {
    const seen = new Set(); const out = [];
    for (const it of items) {
      const k = key ? key(it) : (it.id || it.url);
      if (!k || seen.has(k)) continue;
      seen.add(k); out.push(it);
    }
    return out;
  };

  // ---------------------------------------------------------------- metadata
  SS.meta = function (dom, names) {
    for (const n of [].concat(names)) {
      const el = dom.querySelector(`meta[property="${n}"], meta[name="${n}"], meta[itemprop="${n}"]`);
      const c = el && el.getAttribute('content');
      if (c && c.trim()) return c.trim();
    }
    return null;
  };

  SS.jsonLd = function (dom) {
    const out = [];
    for (const s of SS.qa(dom, 'script[type="application/ld+json"]')) {
      try {
        const v = JSON.parse(s.textContent);
        const push = (x) => { if (!x) return; if (Array.isArray(x)) x.forEach(push); else if (typeof x === 'object') { out.push(x); if (x['@graph']) push(x['@graph']); } };
        push(v);
      } catch (e) { /* ignore */ }
    }
    return out;
  };

  SS.jsonLdOfType = function (dom, types) {
    const want = [].concat(types).map((t) => t.toLowerCase());
    return SS.jsonLd(dom).filter((o) => {
      const t = [].concat(o['@type'] || []).map((x) => String(x).toLowerCase());
      return t.some((x) => want.includes(x));
    });
  };

  SS.canonicalUrl = function (dom, fallback) {
    const l = dom.querySelector('link[rel="canonical"]');
    return SS.absUrl(l && l.getAttribute('href'), fallback) || SS.meta(dom, 'og:url') || fallback;
  };

  // ---------------------------------------------------------------- images
  const LAZY_ATTRS = ['data-src', 'data-lazy-src', 'data-original', 'data-url', 'data-hi-res-src', 'data-full-src', 'data-image', 'data-img-url'];
  SS.pickSrcset = function (srcset) {
    if (!srcset) return null;
    let best = null, bestW = -1;
    for (const part of srcset.split(',')) {
      const bits = part.trim().split(/\s+/);
      if (!bits[0]) continue;
      let w = 0;
      if (bits[1]) { const m = bits[1].match(/^([\d.]+)([wx])$/); if (m) w = parseFloat(m[1]) * (m[2] === 'x' ? 1000 : 1); }
      if (w > bestW) { bestW = w; best = bits[0]; }
    }
    return best;
  };
  SS.imgSrc = function (img, base) {
    if (!img) return null;
    let src = null;
    if (img.tagName === 'PICTURE') { const s = img.querySelector('source[srcset]'); if (s) src = SS.pickSrcset(s.getAttribute('srcset')); img = img.querySelector('img') || img; }
    if (!src) src = SS.pickSrcset(img.getAttribute('srcset') || img.getAttribute('data-srcset'));
    if (!src) for (const a of LAZY_ATTRS) { const v = img.getAttribute(a); if (v && !v.startsWith('data:')) { src = v; break; } }
    if (!src) { const v = img.getAttribute('src'); if (v && !v.startsWith('data:')) src = v; }
    if (!src && img.tagName === 'IMG') { const par = img.closest('picture'); if (par) { const s = par.querySelector('source[srcset]'); if (s) src = SS.pickSrcset(s.getAttribute('srcset')); } }
    return SS.absUrl(src, base);
  };
  SS.imgModel = function (img, base) {
    const url = SS.imgSrc(img, base);
    if (!url) return null;
    const w = parseFloat(img.getAttribute && (img.getAttribute('width') || img.getAttribute('data-width'))) || 0;
    const h = parseFloat(img.getAttribute && (img.getAttribute('height') || img.getAttribute('data-height'))) || 0;
    const m = { url };
    if (w > 1 && h > 1) m.size = { w, h };
    if (w) m.estSize = w >= 300 ? 'large' : 'small';
    return m;
  };
  SS.isTrackingImage = function (img) {
    const w = parseFloat(img.getAttribute('width')) || 0, h = parseFloat(img.getAttribute('height')) || 0;
    if ((w > 0 && w <= 2) || (h > 0 && h <= 2)) return true;
    const src = (img.getAttribute('src') || '').toLowerCase();
    return /pixel|beacon|tracking|spacer|blank\.gif|1x1|\.svg\?.*track/.test(src);
  };

  // ---------------------------------------------------------------- HTML -> Markdown
  const BLOCK_TAGS = new Set(['P', 'DIV', 'SECTION', 'ARTICLE', 'MAIN', 'HEADER', 'FOOTER', 'ASIDE', 'NAV', 'UL', 'OL', 'LI', 'BLOCKQUOTE', 'PRE', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'HR', 'TABLE', 'FIGURE', 'FIGCAPTION', 'DL', 'DT', 'DD', 'ADDRESS', 'DETAILS', 'SUMMARY', 'FORM', 'FIELDSET', 'CENTER', 'BODY', 'HTML']);
  const SKIP_TAGS = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'HEAD', 'META', 'LINK', 'TITLE', 'SVG', 'CANVAS', 'BUTTON', 'INPUT', 'SELECT', 'TEXTAREA', 'OPTION', 'MAP', 'AREA', 'OBJECT', 'EMBED', 'PARAM', 'DIALOG', 'MENU', 'IFRAME_'.slice(0, -1) === 'IFRAME' ? '' : '']);
  SKIP_TAGS.delete('');

  const escapeMd = (s) => s.replace(/([\\`*_{}\[\]#+!|>~])/g, '\\$1');
  const escapeInline = (s) => s.replace(/([\\`*_\[\]])/g, '\\$1').replace(/^(\s*)([#>+-]|\d+\.)(\s)/, (m, a, b, c) => a + '\\' + b + c);

  /**
   * Convert a DOM node (or HTML string) to Markdown.
   * opts: { baseUrl, keepImages=true, keepLinks=true, skipSelector, dropHeroUrl, inlineOnly }
   */
  SS.toMarkdown = function (node, opts) {
    opts = opts || {};
    if (typeof node === 'string') {
      const d = new DOMParser().parseFromString(node, 'text/html');
      if (opts.baseUrl) { const b = d.createElement('base'); b.setAttribute('href', opts.baseUrl); d.head.prepend(b); }
      node = d.body;
    }
    if (!node) return '';
    const base = opts.baseUrl || (node.ownerDocument && node.ownerDocument.baseURI) || SS.__baseUrl;
    const ctx = { base, keepImages: opts.keepImages !== false, keepLinks: opts.keepLinks !== false, skip: opts.skipSelector || null, seenImages: new Set(), dropHero: opts.dropHeroUrl ? SS.normalizeImageUrl(opts.dropHeroUrl) : null, dropHeroSrc: opts.dropHeroUrl || null, listDepth: 0 };
    let md = walk(node, ctx);
    return SS.tidyMarkdown(md);
  };

  SS.normalizeImageUrl = (u) => { try { const x = new URL(u); return (x.origin + x.pathname).toLowerCase().replace(/-\d+x\d+(\.\w+)$/, '$1'); } catch (e) { return String(u || '').toLowerCase(); } };
  // Basename of an image URL with CDN size/crop decorations stripped ("gettyimages-2294747269.jpg"), or '' when it is too generic to compare.
  SS.imageKey = (u) => {
    try {
      const x = new URL(u);
      // Thumbor / proxy URLs embed the origin URL at the end: use that part.
      const m = x.pathname.match(/\/(https?:\/\/.+)$/) || (x.search.match(/[?&](?:url|src|image|u)=([^&]+)/) || [null, null]);
      const inner = m && m[1] ? decodeURIComponent(m[1]) : null;
      if (inner && /^https?:\/\//.test(inner) && inner !== u) return SS.imageKey(inner);
      const segs = x.pathname.split('/').filter(Boolean);
      let base = segs.length ? segs[segs.length - 1] : '';
      // Wagtail/Gothamist-style "fill-2100x1401|format-webp" or trailing size dirs: take the last segment that looks like a file name.
      for (let i = segs.length - 1; i >= 0 && !/\.(jpe?g|png|gif|webp|avif)$/i.test(base); i--) base = segs[i];
      base = decodeURIComponent(base).toLowerCase().replace(/\.(jpe?g|png|gif|webp|avif)$/i, '').replace(/(?:[-_](?:\d{2,4}x\d{2,4}|w\d{2,4}|h\d{2,4}|\d{3,4}w|\d{1,4}|scaled|thumb|thumbnail|large|medium|small|orig|original|cropped))+$/, '');
      if (base.length < 10 || /^(image|img|photo|picture|default|placeholder|hero|thumb|logo|banner|file|untitled|screenshot|screen-shot)[-_\d]*$/.test(base)) return '';
      return base;
    } catch (e) { return ''; }
  };
  SS.sameImage = (a, b) => { if (!a || !b) return false; if (SS.normalizeImageUrl(a) === SS.normalizeImageUrl(b)) return true; const ka = SS.imageKey(a); return !!ka && ka === SS.imageKey(b); };

  SS.tidyMarkdown = function (md) {
    return md
      .replace(/[ \t]+\n/g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      .replace(/^\n+/, '')
      .replace(/\n+$/, '')
      .trim();
  };

  function isHidden(el) {
    if (!el.getAttribute) return false;
    if (el.hasAttribute('hidden')) return true;
    // aria-hidden hides from assistive tech, not from sight; some paywalls stamp it on every body paragraph. Only trust it on small elements.
    if (el.getAttribute('aria-hidden') === 'true') {
      const t = SS.ws(el.textContent); if (t.length < 120 || !/[.!?…]/.test(t)) return true;
      let linkLen = 0; for (const a of el.querySelectorAll('a')) linkLen += SS.ws(a.textContent).length;
      if (linkLen / t.length > 0.3) return true;
    }
    const st = el.getAttribute('style');
    if (st && /display\s*:\s*none|visibility\s*:\s*hidden/i.test(st)) return true;
    return false;
  }

  function walk(node, ctx) {
    let out = '';
    for (const child of Array.from(node.childNodes)) out += walkNode(child, ctx);
    return out;
  }

  function inlineText(node, ctx) {
    // Render children as inline content only (used for links/headings/list items).
    return walk(node, ctx);
  }

  function walkNode(node, ctx) {
    if (node.nodeType === 3) {
      let t = node.nodeValue;
      const inPre = node.parentElement && node.parentElement.closest('pre');
      if (inPre) return t;
      t = t.replace(/\s+/g, ' ');
      if (!t.trim()) return t ? ' ' : '';
      // Text directly after a block element (or first in a block) shouldn't carry leading whitespace.
      const prev = node.previousSibling;
      const prevIsBlock = prev && prev.nodeType === 1 && (BLOCK_TAGS.has(prev.tagName) || prev.tagName === 'BR');
      if (prevIsBlock || (!prev && node.parentElement && BLOCK_TAGS.has(node.parentElement.tagName))) t = t.replace(/^\s+/, '');
      return escapeInline(t);
    }
    if (node.nodeType !== 1) return '';
    const el = node; const tag = el.tagName;
    if (SKIP_TAGS.has(tag)) return '';
    if (isHidden(el)) return '';
    if (ctx.skip && el.matches && el.matches(ctx.skip)) return '';
    switch (tag) {
      case 'BR': return '  \n';
      case 'HR': return '\n\n---\n\n';
      case 'H1': case 'H2': case 'H3': case 'H4': case 'H5': case 'H6': {
        const level = Math.min(6, Math.max(2, parseInt(tag[1], 10))); // demote h1 in body text to h2
        const t = SS.ws(inlineText(el, ctx));
        return t ? `\n\n${'#'.repeat(level)} ${t}\n\n` : '';
      }
      case 'P': { const t = walk(el, ctx); return t.trim() ? `\n\n${t.trim()}\n\n` : ''; }
      case 'STRONG': case 'B': { const t = walk(el, ctx); const s = t.trim(); if (!s) return t; return t.replace(s, `**${s}**`); }
      case 'EM': case 'I': case 'CITE': case 'DFN': case 'VAR': { const t = walk(el, ctx); const s = t.trim(); if (!s) return t; return t.replace(s, `*${s}*`); }
      case 'DEL': case 'S': case 'STRIKE': { const t = walk(el, ctx).trim(); return t ? `~~${t}~~` : ''; }
      case 'MARK': case 'U': case 'SPAN': case 'FONT': case 'SMALL': case 'BIG': case 'ABBR': case 'TIME': case 'LABEL': case 'SUP': case 'SUB': case 'INS': case 'Q': case 'KBD': case 'SAMP': case 'DATA': case 'BDI': case 'BDO': case 'WBR': return walk(el, ctx);
      case 'CODE': case 'TT': {
        if (el.closest('pre')) return el.textContent;
        const t = el.textContent.replace(/\n/g, ' ');
        if (!t.trim()) return '';
        const fence = t.includes('`') ? '``' : '`';
        return `${fence}${t}${fence}`;
      }
      case 'PRE': {
        const code = el.querySelector('code');
        let lang = '';
        const cls = ((code && code.className) || el.className || '') + '';
        const m = cls.match(/(?:language|lang|brush)[-:\s]([\w+#-]+)/i); if (m) lang = m[1];
        const text = (code || el).textContent.replace(/\n+$/, '');
        return `\n\n\`\`\`${lang}\n${text}\n\`\`\`\n\n`;
      }
      case 'A': {
        const href = SS.absUrl(el.getAttribute('href'), ctx.base);
        const inner = walk(el, ctx);
        const t = inner.trim();
        if (!t) return inner.includes('![') ? inner : '';
        if (!ctx.keepLinks || !href || href.startsWith('#') || t.startsWith('![')) return inner;
        // Don't nest links in links; use plain text for anchors that are just fragments.
        return inner.replace(t, `[${t}](${href})`);
      }
      case 'IMG': {
        if (!ctx.keepImages || SS.isTrackingImage(el)) return '';
        const src = SS.imgSrc(el, ctx.base);
        if (!src) return '';
        const n = SS.normalizeImageUrl(src);
        if (ctx.dropHero && (n === ctx.dropHero || SS.sameImage(src, ctx.dropHeroSrc))) { ctx.dropHero = null; return ''; }
        if (ctx.seenImages.has(n)) return '';
        ctx.seenImages.add(n);
        const alt = SS.ws(el.getAttribute('alt') || '').replace(/[\[\]]/g, '');
        return `\n\n![${alt}](${src})\n\n`;
      }
      case 'PICTURE': {
        const img = el.querySelector('img');
        if (img) return walkNode(img, ctx);
        const src = SS.imgSrc(el, ctx.base);
        return src && ctx.keepImages ? `\n\n![](${src})\n\n` : '';
      }
      case 'VIDEO': {
        const poster = SS.absUrl(el.getAttribute('poster'), ctx.base);
        const src = SS.absUrl(el.getAttribute('src') || (el.querySelector('source') && el.querySelector('source').getAttribute('src')), ctx.base);
        if (poster && ctx.keepImages) return `\n\n![video](${poster})\n\n`;
        if (src) return `\n\n[Video](${src})\n\n`;
        return '';
      }
      case 'AUDIO': { const src = SS.absUrl(el.getAttribute('src') || (el.querySelector('source') && el.querySelector('source').getAttribute('src')), ctx.base); return src ? `\n\n[Audio](${src})\n\n` : ''; }
      case 'IFRAME': {
        const src = SS.absUrl(el.getAttribute('src') || el.getAttribute('data-src'), ctx.base);
        if (!src || src === 'about:blank') return '';
        const yt = src.match(/youtube(?:-nocookie)?\.com\/embed\/([\w-]+)/) || src.match(/youtu\.be\/([\w-]+)/);
        if (yt) return `\n\n[YouTube video](https://www.youtube.com/watch?v=${yt[1]})\n\n`;
        const title = SS.ws(el.getAttribute('title') || '') || 'Embedded content';
        return `\n\n[${title}](${src})\n\n`;
      }
      case 'BLOCKQUOTE': {
        const inner = SS.tidyMarkdown(walk(el, ctx));
        if (!inner) return '';
        return '\n\n' + inner.split('\n').map((l) => (l ? '> ' + l : '>')).join('\n') + '\n\n';
      }
      case 'UL': case 'OL': {
        const ordered = tag === 'OL';
        let start = parseInt(el.getAttribute('start') || '1', 10) || 1;
        let out = '\n\n';
        let i = 0;
        for (const li of Array.from(el.children)) {
          if (li.tagName !== 'LI') { const t = walkNode(li, ctx).trim(); if (t) out += t + '\n'; continue; }
          ctx.listDepth++;
          const inner = SS.tidyMarkdown(walk(li, ctx)).replace(/\n\n(?=(?:- |\d+\. ))/g, '\n');
          ctx.listDepth--;
          if (!inner) continue;
          const marker = ordered ? `${start + i}. ` : '- ';
          const indent = ' '.repeat(marker.length);
          out += marker + inner.split('\n').map((l, j) => (j === 0 ? l : indent + l)).join('\n') + '\n';
          i++;
        }
        return out + '\n';
      }
      case 'LI': { const inner = SS.tidyMarkdown(walk(el, ctx)); return inner ? '\n- ' + inner + '\n' : ''; }
      case 'DL': {
        let out = '\n\n';
        for (const c of Array.from(el.children)) {
          const t = SS.tidyMarkdown(walk(c, ctx)); if (!t) continue;
          out += c.tagName === 'DT' ? `**${t}**\n` : `: ${t}\n\n`;
        }
        return out + '\n';
      }
      case 'TABLE': return tableToMarkdown(el, ctx);
      case 'FIGURE': {
        const cap = el.querySelector('figcaption');
        let body = '';
        for (const c of Array.from(el.childNodes)) if (c !== cap) body += walkNode(c, ctx);
        body = SS.tidyMarkdown(body);
        const capText = cap ? SS.ws(walk(cap, ctx)) : '';
        if (!body && !capText) return '';
        return `\n\n${body}${body && capText ? '\n\n' : ''}${capText ? '*' + capText + '*' : ''}\n\n`;
      }
      case 'FIGCAPTION': { const t = SS.ws(walk(el, ctx)); return t ? `\n\n*${t}*\n\n` : ''; }
      case 'DETAILS': { const s = el.querySelector('summary'); let out = ''; if (s) out += `\n\n**${SS.ws(walk(s, ctx))}**\n\n`; for (const c of Array.from(el.childNodes)) if (c !== s) out += walkNode(c, ctx); return out; }
      default: {
        if (BLOCK_TAGS.has(tag) || tag === 'TR' || tag === 'TD' || tag === 'TH' || tag === 'TBODY' || tag === 'THEAD') {
          const t = walk(el, ctx);
          return t.trim() ? `\n\n${t.trim()}\n\n` : '';
        }
        if (tag.includes('-')) { // custom elements: treat as block-ish containers
          const t = walk(el, ctx);
          return t.trim() ? `\n${t}\n` : '';
        }
        return walk(el, ctx);
      }
    }
  }

  function tableToMarkdown(table, ctx) {
    const rows = Array.from(table.querySelectorAll(':scope > tr, :scope > thead > tr, :scope > tbody > tr, :scope > tfoot > tr'));
    if (!rows.length) return '';
    const cells = rows.map((r) => Array.from(r.children).filter((c) => c.tagName === 'TD' || c.tagName === 'TH').map((c) => SS.ws(walk(c, ctx)).replace(/\|/g, '\\|')));
    const width = Math.max(...cells.map((r) => r.length));
    if (width === 0) return '';
    if (width === 1) { // layout table: render as paragraphs
      return '\n\n' + cells.map((r) => r[0]).filter(Boolean).join('\n\n') + '\n\n';
    }
    let out = '\n\n';
    const hasHeader = rows[0].querySelector('th') != null;
    const norm = (r) => { const c = r.slice(); while (c.length < width) c.push(''); return '| ' + c.join(' | ') + ' |'; };
    out += norm(cells[0]) + '\n';
    out += '| ' + Array(width).fill('---').join(' | ') + ' |\n';
    for (let i = hasHeader ? 1 : 1; i < cells.length; i++) out += norm(cells[i]) + '\n';
    if (!hasHeader) out = out.replace(/^\n\n/, '\n\n');
    return out + '\n';
  }

  // ---------------------------------------------------------------- feeds (RSS / Atom / JSON Feed)
  SS.parseFeed = function (text, baseUrl) {
    text = String(text || '').replace(/^\uFEFF/, '').trim();
    if (text.startsWith('{')) return parseJsonFeed(JSON.parse(text), baseUrl);
    let doc = new DOMParser().parseFromString(text, 'text/xml');
    if (doc.querySelector('parsererror')) {
      // Salvage common breakage: junk before the prolog, and namespace prefixes used without a declaration.
      let fixed = text.slice(text.indexOf('<'));
      const KNOWN = { media: 'http://search.yahoo.com/mrss/', content: 'http://purl.org/rss/1.0/modules/content/', dc: 'http://purl.org/dc/elements/1.1/', atom: 'http://www.w3.org/2005/Atom', itunes: 'http://www.itunes.com/dtds/podcast-1.0.dtd', slash: 'http://purl.org/rss/1.0/modules/slash/', wfw: 'http://wellformedweb.org/CommentAPI/', sy: 'http://purl.org/rss/1.0/modules/syndication/', georss: 'http://www.georss.org/georss', feedburner: 'http://rssnamespace.org/feedburner/ext/1.0', g: 'http://base.google.com/ns/1.0', yt: 'http://www.youtube.com/xml/schemas/2015', snf: 'http://www.smartnews.be/snf', nyt: 'http://www.nytimes.com/namespaces/rss/2.0', dcterms: 'http://purl.org/dc/terms/' };
      const rootMatch = fixed.match(/<(rss|feed|rdf:RDF)\b[^>]*>/i);
      if (rootMatch) {
        const used = new Set(); for (const m of fixed.matchAll(/<\/?([A-Za-z][\w-]*):[A-Za-z]/g)) used.add(m[1]);
        let root = rootMatch[0];
        for (const p of used) { if (KNOWN[p] && !new RegExp('xmlns:' + p + '=').test(root)) root = root.replace(/>$/, ' xmlns:' + p + '="' + KNOWN[p] + '">'); }
        fixed = fixed.replace(rootMatch[0], root);
      }
      fixed = fixed.replace(/&(?!(?:[a-zA-Z]+|#\d+|#x[0-9a-fA-F]+);)/g, '&amp;'); // bare ampersands
      const doc2 = new DOMParser().parseFromString(fixed, 'text/xml');
      if (doc2.querySelector('parsererror')) throw new Error('feed parse error: ' + SS.text(doc.querySelector('parsererror')).slice(0, 200));
      doc = doc2;
    }
    return parseXmlFeed(doc, baseUrl);
  };

  function childText(el, names) {
    for (const n of [].concat(names)) {
      for (const c of Array.from(el.children)) {
        const local = c.localName || c.tagName;
        const full = c.tagName;
        if (local === n || full === n || full.endsWith(':' + n)) { const t = c.textContent; if (t && t.trim()) return t.trim(); }
      }
    }
    return null;
  }
  function childEl(el, names) {
    for (const n of [].concat(names)) for (const c of Array.from(el.children)) { const local = c.localName || c.tagName; if (local === n || c.tagName === n || c.tagName.endsWith(':' + n)) return c; }
    return null;
  }

  function parseXmlFeed(doc, baseUrl) {
    const root = doc.documentElement;
    const isAtom = root.localName === 'feed';
    const isRdf = root.localName === 'RDF';
    const channel = isAtom ? root : (root.querySelector('channel') || root);
    const feed = { title: SS.ws(childText(channel, 'title')), link: null, items: [] };
    if (isAtom) {
      const alt = Array.from(channel.children).find((c) => c.localName === 'link' && (c.getAttribute('rel') || 'alternate') === 'alternate');
      feed.link = SS.absUrl(alt && alt.getAttribute('href'), baseUrl);
    } else feed.link = SS.absUrl(childText(channel, 'link'), baseUrl);
    const base = feed.link || baseUrl;
    const entries = isAtom ? Array.from(root.children).filter((c) => c.localName === 'entry') : Array.from(doc.getElementsByTagName('item'));
    for (const e of entries) {
      const it = { title: SS.ws(childText(e, 'title')), images: [] };
      if (isAtom) {
        const links = Array.from(e.children).filter((c) => c.localName === 'link');
        const alt = links.find((l) => (l.getAttribute('rel') || 'alternate') === 'alternate' && (!l.getAttribute('type') || /html/.test(l.getAttribute('type')))) || links.find((l) => (l.getAttribute('rel') || 'alternate') === 'alternate') || links[0];
        it.url = SS.absUrl(alt && alt.getAttribute('href'), base);
        it.id = childText(e, 'id') || it.url;
        it.date = childText(e, ['published', 'updated']);
        const c = childEl(e, 'content'); const s = childEl(e, 'summary');
        it.contentHtml = c ? atomContent(c) : null;
        it.summaryHtml = s ? atomContent(s) : null;
        const a = childEl(e, 'author'); it.author = a ? SS.ws(childText(a, 'name')) : null;
        for (const l of links) if (l.getAttribute('rel') === 'enclosure' && /^image\//.test(l.getAttribute('type') || '')) it.images.push({ url: SS.absUrl(l.getAttribute('href'), base) });
        const rl = links.find((l) => l.getAttribute('rel') === 'replies' && /html/.test(l.getAttribute('type') || '')); if (rl) it.commentsUrl = SS.absUrl(rl.getAttribute('href'), base);
      } else {
        it.url = SS.absUrl(childText(e, 'link') || (childEl(e, 'link') && childEl(e, 'link').getAttribute('href')), base);
        if (!it.url && isRdf) it.url = e.getAttribute('rdf:about');
        it.id = childText(e, 'guid') || it.url;
        it.date = childText(e, ['pubDate', 'date', 'published', 'updated']);
        it.contentHtml = childText(e, ['encoded', 'content:encoded', 'content']);
        it.summaryHtml = childText(e, 'description');
        it.author = SS.ws(childText(e, ['creator', 'dc:creator', 'author']) || '') || null;
        it.commentsUrl = childText(e, 'comments');
        const cc = childText(e, ['commentRss', 'slash:comments', 'comments_count']); if (cc && /^\d+$/.test(cc)) it.commentsCount = parseInt(cc, 10);
        for (const enc of Array.from(e.children).filter((c) => c.localName === 'enclosure')) { const t = enc.getAttribute('type') || ''; const u = SS.absUrl(enc.getAttribute('url'), base); if (u && /^image\//.test(t)) it.images.push({ url: u }); else if (u && !it.enclosure) it.enclosure = { url: u, type: t }; }
        for (const mc of Array.from(e.getElementsByTagName('*')).filter((c) => (c.localName === 'content' || c.localName === 'thumbnail') && c.namespaceURI && c.namespaceURI.includes('media'))) {
          const u = SS.absUrl(mc.getAttribute('url'), base); const t = mc.getAttribute('type') || mc.getAttribute('medium') || '';
          if (u && (/^image/.test(t) || mc.localName === 'thumbnail' || /\.(jpe?g|png|gif|webp)(\?|$)/i.test(u))) { const m = { url: u }; const w = parseFloat(mc.getAttribute('width')), h = parseFloat(mc.getAttribute('height')); if (w && h) m.size = { w, h }; it.images.push(m); }
        }
      }
      if (!it.url) continue;
      feed.items.push(it);
    }
    return feed;
  }
  function atomContent(el) {
    const type = el.getAttribute('type') || 'text';
    if (type === 'xhtml') { const div = el.querySelector('div') || el; return new XMLSerializer().serializeToString(div); }
    if (type === 'text') return '<p>' + SS.ws(el.textContent).replace(/</g, '&lt;') + '</p>';
    return el.textContent;
  }
  function parseJsonFeed(j, baseUrl) {
    const feed = { title: j.title, link: j.home_page_url, items: [] };
    for (const e of j.items || []) {
      const it = { id: e.id || e.url, url: SS.absUrl(e.url || e.external_url, baseUrl), title: SS.ws(e.title), date: e.date_published, images: [] };
      it.contentHtml = e.content_html || (e.content_text ? '<p>' + e.content_text.replace(/</g, '&lt;').replace(/\n/g, '<br>') + '</p>' : null);
      it.summaryHtml = e.summary || null;
      it.author = (e.authors && e.authors[0] && e.authors[0].name) || (e.author && e.author.name) || null;
      if (e.image) it.images.push({ url: e.image });
      if (it.url) feed.items.push(it);
    }
    return feed;
  }

  /// Turn a parsed feed into an ArticleListing item.
  /// opts: { isFullText, siteNames (for title cleanup), maxItems }
  SS.feedToListing = function (feed, opts) {
    opts = opts || {};
    const items = [];
    for (const e of feed.items.slice(0, opts.maxItems || 100)) {
      const item = { id: e.id || e.url, url: e.url, mainText: SS.cleanTitle(e.title, opts.siteNames), images: e.images.slice(), publishedAt: e.date || undefined, author: e.author || undefined, commentsUrl: e.commentsUrl || undefined, commentsCount: e.commentsCount };
      const html = e.contentHtml || e.summaryHtml || '';
      // Treat feed content as the full article only when the rule says so, or when it is clearly more than a teaser.
      const teaser = e.contentHtml ? /(read more|continue reading|read the full|full story|the post .* appeared first on|…|\.\.\.)\s*(<[^>]+>\s*)*$/i.test(e.contentHtml) : true;
      const hasBody = opts.isFullText === false ? false : ((opts.isFullText && html.length > 0) || !!(e.contentHtml && (e.contentHtml.length > 1500 || (e.contentHtml.length > 200 && !teaser))));
      if (html) {
        const doc = new DOMParser().parseFromString(html, 'text/html');
        const b = doc.createElement('base'); b.setAttribute('href', e.url); doc.head.prepend(b);
        // Collect images.
        for (const img of Array.from(doc.querySelectorAll('img'))) { if (SS.isTrackingImage(img)) continue; const m = SS.imgModel(img, e.url); if (m && !item.images.some((x) => x.url === m.url)) item.images.push(m); }
        const md = SS.toMarkdown(doc.body, { baseUrl: e.url });
        if (opts.isFullText || hasBody) {
          const hero = item.images[0] ? item.images[0].url : undefined;
          item.fullArticleContent = { title: item.mainText || '', markdown: hero ? SS.toMarkdown(doc.body, { baseUrl: e.url, dropHeroUrl: hero }) : md, heroImage: hero, author: item.author, publishedAt: item.publishedAt };
        } else {
          item.secondaryText = SS.ws(doc.body.textContent).slice(0, 300) || undefined;
        }
      }
      if (!item.mainText && !item.secondaryText && !item.fullArticleContent) continue;
      items.push(item);
    }
    return SS.listing(SS.dedupe(items), { title: feed.title || undefined });
  };

  // ---------------------------------------------------------------- listing helpers
  /// Build a listing item from an anchor-ish element. Returns null when there is no usable url/text.
  SS.itemFromLink = function (a, base, extra) {
    const url = SS.absUrl(a && a.getAttribute('href'), base);
    const text = SS.text(a);
    if (!url || !text) return null;
    return Object.assign({ id: url, url, mainText: text, images: [] }, extra || {});
  };

  /// Best-effort article metadata from a document: title, hero image, author, date, description.
  SS.docMeta = function (dom, url) {
    const ld = SS.jsonLdOfType(dom, ['Article', 'NewsArticle', 'BlogPosting', 'ReportageNewsArticle', 'TechArticle', 'ScholarlyArticle', 'LiveBlogPosting'])[0];
    const title = SS.meta(dom, ['og:title', 'twitter:title']) || (ld && ld.headline) || SS.text(dom.querySelector('title'));
    let hero = SS.meta(dom, ['og:image', 'og:image:url', 'twitter:image', 'twitter:image:src']);
    if (!hero && ld && ld.image) { const im = [].concat(ld.image)[0]; hero = typeof im === 'string' ? im : (im && im.url); }
    hero = SS.absUrl(hero, url);
    let author = SS.meta(dom, ['author', 'article:author', 'parsely-author', 'sailthru.author', 'dc.creator', 'byl']);
    if ((!author || /^https?:/.test(author)) && ld && ld.author) { const a = [].concat(ld.author)[0]; author = typeof a === 'string' ? a : (a && a.name) || author; }
    if (author && /^https?:/.test(author)) author = null;
    const date = SS.meta(dom, ['article:published_time', 'parsely-pub-date', 'datePublished', 'date', 'dc.date', 'sailthru.date', 'pubdate', 'publish-date', 'og:updated_time']) || (ld && (ld.datePublished || ld.dateCreated)) || null;
    const description = SS.meta(dom, ['og:description', 'description', 'twitter:description']) || (ld && ld.description) || null;
    const site = SS.meta(dom, ['og:site_name', 'application-name']) || null;
    return { title: SS.ws(title), heroImage: hero || undefined, author: author ? SS.ws(author) : undefined, publishedAt: date || undefined, excerpt: description ? SS.ws(description) : undefined, siteName: site, ld };
  };

  /// Compose an ArticleContent item from a content element, handling hero de-dup and metadata.
  SS.articleFromElement = function (dom, url, contentEl, opts) {
    opts = opts || {};
    const meta = SS.docMeta(dom, url);
    const title = opts.title || meta.title;
    const hero = opts.heroImage === null ? undefined : (opts.heroImage || meta.heroImage);
    const markdown = SS.toMarkdown(contentEl, { baseUrl: url, dropHeroUrl: hero, skipSelector: opts.skipSelector });
    return SS.article({ title: SS.cleanTitle(title, opts.siteNames || meta.siteName), markdown, heroImage: hero, author: opts.author || meta.author, publishedAt: opts.publishedAt || meta.publishedAt, excerpt: meta.excerpt });
  };

  /// Remove elements matching selectors (mutates a cloned node; returns the clone).
  SS.clean = function (el, selectors) {
    const c = el.cloneNode(true);
    for (const s of [].concat(selectors || [])) for (const x of Array.from(c.querySelectorAll(s))) x.remove();
    return c;
  };

  /// Parse an HTML string into a document with a base URL so relative links resolve.
  SS.parseHTML = function (html, url) {
    const d = new DOMParser().parseFromString(html, 'text/html');
    if (url && !d.querySelector('base[href]')) { const b = d.createElement('base'); b.setAttribute('href', url); (d.head || d.documentElement).prepend(b); }
    return d;
  };

  /// Relative-time / date parsing to ISO when possible.
  SS.isoDate = function (s) {
    if (!s) return undefined;
    const d = new Date(s);
    return isNaN(d.getTime()) ? undefined : d.toISOString();
  };

  /// Sleep helper for dynamic extractors.
  SS.sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  // Simple debug log collector, surfaced by the engine.
  SS.__logs = [];
  SS.log = (...args) => { try { SS.__logs.push(args.map((a) => (typeof a === 'string' ? a : JSON.stringify(a))).join(' ')); } catch (e) { SS.__logs.push(String(args)); } };

  global.SS = SS;
})(typeof globalThis !== 'undefined' ? globalThis : this);
