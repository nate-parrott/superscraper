// anyarticle: heuristic article extraction for sites without a dedicated rule.
// Static HTML only. Operates on `dom` (a DOMParser document with <base>), `url`.
// Philosophy: Readability-style scoring, but biased toward keeping slightly too much
// rather than too little. No per-site carve-outs — put those in a site rule.

const RE = {
  unlikely: /-ad-|ad-|advert|banner|breadcrumb|combx|comment|community|cover-wrap|disqus|extra|footer|gdpr|header|legends|masthead|menu|modal|newsletter|pager|pagination|popup|promo|related|remark|replies|rss|shoutbox|sidebar|skyscraper|social|sponsor|subscribe|supplemental|share|sharing|toolbar|tooltip|widget|yom-remote|cookie|login|signup|sign-up|recommend|trending|most-read|mostread|read-next|readnext|nav\b|navigation|outbrain|taboola|byline-share|jump-link|skip-link/i,
  maybe: /and|article|body|column|content|main|shadow|story|post|entry|text/i,
  // Classes that mark recirculation / chrome so reliably that they beat a `maybe` match (e.g. "jp-relatedposts", "inline-block-related-list").
  strong: /related|recirc|recommend|trending|most-?(read|popular|viewed|shared)|read-?next|up-?next|next-?article|newsletter|promo|sponsor|outbrain|taboola|share-?(bar|tools|buttons|icons)|social-?(share|links|buttons|icons)|disqus|comments?-?(container|section|list|wrapper)|jp-relatedposts|vjs-|video-?js|jw-?player|now-?playing|also-?read|see-?also|more-?(from|on|stories|articles|like)|you-?may-?(also-)?like|popular-?(posts|stories|articles)|cookie-?(banner|notice|consent)|consent-?(banner|manager)|gdpr|post-?nav|page-?nav|navigation|pager|donat|pledge|support-?us|membership|become-a-member|fundrais|author-?(bio|card|box|info|block|details)|about-the-author|bio-?(card|box)|contributor-?(bio|card)/i,
  gallery: /gallery|carousel|slideshow|slider|lightbox/i,
  positive: /article|body|content|entry|hentry|h-entry|main|page|pagination|post|text|blog|story|prose|markdown|rich-text|richtext|wysiwyg|longform|chapter/i,
  negative: /-ad-|hidden|^hid$|\bhid\b|banner|combx|comment|com-|contact|foot|footer|footnote|gdpr|masthead|media|meta|outbrain|promo|related|scroll|share|shoutbox|sidebar|skyscraper|sponsor|shopping|tags|tool|widget|caption|credit|byline|author-bio|bio|newsletter|subscribe|recirc|teaser|tease|excerpt|summary|dek|kicker|label|breadcrumb/i,
  byline: /byline|author|dateline|writtenby|p-author|posted-by|post-meta|entry-meta|article-meta|timestamp|pubdate|publish/i,
  videoOrEmbed: /\/\/(www\.)?((dailymotion|youtube|youtube-nocookie|player\.vimeo|v\.qq)\.com|(archive|upload\.wikimedia)\.org|player\.twitch\.tv)/i,
};

const DIV_TO_P = new Set(['BLOCKQUOTE', 'DL', 'DIV', 'IMG', 'OL', 'P', 'PRE', 'TABLE', 'UL', 'FIGURE', 'PICTURE', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'MAIN', 'HEADER', 'FOOTER', 'NAV', 'ASIDE', 'SECTION', 'ARTICLE', 'FORM', 'HR', 'DETAILS', 'IFRAME', 'VIDEO']);

function classAndId(el) { return ((el.getAttribute && (el.getAttribute('class') || '')) + ' ' + (el.id || '')).trim(); }
function textOf(el) { return SS.ws(el.textContent); }
function linkDensity(el) {
  const len = textOf(el).length; if (!len) return 0;
  let linkLen = 0;
  for (const a of el.querySelectorAll('a')) { const h = a.getAttribute('href') || ''; const coef = /^#/.test(h) ? 0.3 : 1; linkLen += textOf(a).length * coef; }
  return linkLen / len;
}
function classWeight(el) {
  let w = 0; const s = classAndId(el);
  if (!s) return 0;
  if (RE.negative.test(s)) w -= 25;
  if (RE.positive.test(s)) w += 25;
  const role = el.getAttribute('role') || '';
  if (/main|article/.test(role)) w += 25;
  if (/navigation|banner|contentinfo|complementary|search|dialog/.test(role)) w -= 40;
  if (el.tagName === 'ARTICLE' || el.tagName === 'MAIN') w += 15;
  if (el.getAttribute('itemprop') === 'articleBody') w += 40;
  if (['ASIDE', 'NAV', 'FOOTER', 'HEADER', 'FORM'].includes(el.tagName)) w -= 30;
  return w;
}
function initScore(el) {
  let s = 0;
  switch (el.tagName) {
    case 'DIV': s = 5; break;
    case 'PRE': case 'TD': case 'BLOCKQUOTE': s = 3; break;
    case 'ADDRESS': case 'OL': case 'UL': case 'DL': case 'DD': case 'DT': case 'LI': case 'FORM': s = -3; break;
    case 'H1': case 'H2': case 'H3': case 'H4': case 'H5': case 'H6': case 'TH': s = -5; break;
    case 'ARTICLE': case 'MAIN': case 'SECTION': s = 8; break;
  }
  return s + classWeight(el);
}

function logRemoval(el, why) { const t = textOf(el).length; if (t > 400) SS.log('prepare removed', why, el.tagName, classAndId(el).slice(0, 60), 'text=' + t); }
function prepare(doc) {
  // Remove obvious noise before scoring.
  // Forms that wrap real content (Mayo Clinic wraps the whole article in <form>): unwrap instead of deleting.
  for (const f of Array.from(doc.querySelectorAll('form'))) {
    if (Array.from(f.querySelectorAll('p')).filter((p) => textOf(p).length > 80).length >= 3 && textOf(f).length > 1500) f.replaceWith(...Array.from(f.childNodes));
  }
  for (const el of Array.from(doc.querySelectorAll('script, style, noscript, template, link, iframe[src*="ads"], svg, canvas, form, input, button, select, textarea, dialog, [aria-modal="true"], .sr-only, .visually-hidden, .screen-reader-text'))) {
    // keep noscript img fallbacks by unwrapping (lazy images)
    if (el.tagName === 'NOSCRIPT') { const img = el.textContent && /<img/i.test(el.textContent) ? el.textContent : null; if (img) { const t = doc.createElement('span'); t.innerHTML = img; el.replaceWith(t); continue; } }
    el.remove();
  }
  for (const el of Array.from(doc.querySelectorAll('[hidden], [aria-hidden="true"]'))) {
    // aria-hidden wrappers sometimes contain the real content (icons more often); only drop small ones.
    if (textOf(el).length < 200) el.remove();
  }
  for (const el of Array.from(doc.querySelectorAll('[style]'))) {
    const st = el.getAttribute('style') || '';
    if (/display\s*:\s*none|visibility\s*:\s*hidden/i.test(st) && textOf(el).length < 500) { logRemoval(el, 'style-hidden'); el.remove(); }
  }
  // Unlikely candidates: drop unless they look like content containers.
  for (const el of Array.from(doc.body.querySelectorAll('*'))) {
    if (!el.isConnected) continue;
    const s = classAndId(el);
    const tag = el.tagName;
    if (tag === 'BODY' || tag === 'HTML' || tag === 'A') continue;
    const realParas = (x) => Array.from(x.querySelectorAll('p')).filter((p) => textOf(p).length > 80).length;
    if (['NAV', 'ASIDE', 'FOOTER'].includes(tag) && (textOf(el).length < 2000 || realParas(el) < 4)) { logRemoval(el, 'tag'); el.remove(); continue; }
    if (tag === 'HEADER' && !el.closest('article, main, [role="main"]') && textOf(el).length < 1500) { logRemoval(el, 'header'); el.remove(); continue; }
    const role = el.getAttribute('role');
    if (role && /navigation|banner|contentinfo|complementary|search|menu|dialog|alert/.test(role) && (textOf(el).length < 2000 || realParas(el) < 4)) { logRemoval(el, 'role'); el.remove(); continue; }
    if (s && RE.strong.test(s) && /^(DIV|SECTION|UL|OL|ASIDE|TABLE|FIGURE|LI|SPAN|FOOTER|HEADER)$/.test(tag) && !el.querySelector('article, main') && textOf(el).length < 2500 && realParas(el) <= 4) { logRemoval(el, 'strong'); el.remove(); continue; }
    // Embedded galleries / carousels: many image items or slide headings, typically unrelated to the article. Keep single-figure "galleries".
    if (s && RE.gallery.test(s) && tag !== 'ARTICLE' && tag !== 'MAIN' && !el.querySelector('article, main')) {
      const items = Array.from(el.querySelectorAll('li, figure, [class*="item"], [class*="slide"]')).filter((x) => x.querySelector('img, picture')).length;
      const heads = el.querySelectorAll('h2, h3, h4').length;
      const dense = heads >= 6 && textOf(el).length / heads < 600;
      if ((items >= 6 && realParas(el) <= items) || (dense && realParas(el) <= heads)) { logRemoval(el, 'gallery'); el.remove(); continue; }
    }
    if (s && RE.unlikely.test(s) && !RE.maybe.test(s) && !el.closest('[itemprop="articleBody"]') && tag !== 'BODY' && tag !== 'ARTICLE' && tag !== 'MAIN' && !el.querySelector('article')) {
      // Don't remove huge blocks on a class-name hunch — a "comment" regex hit on the page wrapper would nuke everything.
      if (textOf(el).length < 3000) { logRemoval(el, 'unlikely'); el.remove(); continue; }
    }
  }
}

function scoreCandidates(doc) {
  const candidates = new Map();
  const elems = Array.from(doc.body.querySelectorAll('p, pre, td, div'));
  for (const el of elems) {
    // Only consider divs that hold text directly (no block children).
    if (el.tagName === 'DIV') {
      const hasBlock = Array.from(el.children).some((c) => DIV_TO_P.has(c.tagName) || c.tagName.includes('-') || (c.tagName === 'SPAN' && SS.ws(c.textContent).length > 200));
      if (hasBlock) continue;
      if (el.closest('nav, aside, footer, [role="navigation"], [role="contentinfo"]')) continue;
    }
    const parent = el.parentElement; if (!parent) continue;
    const grand = parent.parentElement;
    const text = textOf(el);
    if (text.length < 25) continue;
    let score = 1 + Math.min(text.split(/[,،，]/).length, 12) + Math.min(Math.floor(text.length / 100), 3);
    if (el.tagName === 'PRE') score += 3;
    if (el.tagName === 'TD') score *= 0.5;
    if (!candidates.has(parent)) candidates.set(parent, initScore(parent));
    candidates.set(parent, candidates.get(parent) + score);
    if (grand && grand !== doc.body && grand.tagName !== 'HTML') {
      if (!candidates.has(grand)) candidates.set(grand, initScore(grand));
      candidates.set(grand, candidates.get(grand) + score / 2);
    }
  }
  const scored = [];
  for (const [el, s] of candidates) {
    const final = s * (1 - linkDensity(el));
    scored.push({ el, score: final });
  }
  scored.sort((a, b) => b.score - a.score);
  return scored;
}

// A sibling that reads like body copy: real sentences, few links, no nav/recirc markers.
function proseBlock(el) {
  if (!/^(DIV|SECTION|P|SPAN|BLOCKQUOTE|UL|OL|H[2-6])$/.test(el.tagName)) return false;
  const t = textOf(el); if (t.length < 60 || t.length > 6000) return false;
  if (linkDensity(el) > 0.2) return false;
  if (!/[.!?…”"»)]/.test(t)) return false;
  const s = classAndId(el);
  if (s && (RE.strong.test(s) || (RE.unlikely.test(s) && !RE.maybe.test(s)) || RE.byline.test(s))) return false;
  if (el.querySelectorAll('a').length > 6) return false;
  if (el.querySelectorAll('h2, h3, h4').length > 2 && el.querySelectorAll('p').length < 3) return false;
  if (/^(enjoyed|share|subscribe|sign up|signup|join|follow|support|donate|like this|want more|read more|learn more|now playing|watch|listen|related|more from|advertisement|sponsored|thanks for reading|leave a comment|comments?)\b/i.test(t)) return false;
  if (el.querySelector('form, input, button, textarea')) return false;
  const words = t.split(/\s+/).length;
  return words >= 10;
}
function pickTop(doc, scored) {
  if (!scored.length) return null;
  let top = scored[0].el;
  // If a strong semantic container exists and contains the top candidate (or vice versa), prefer the semantic one when close in size.
  const semantic = doc.querySelector('[itemprop="articleBody"]') || null;
  if (semantic && (semantic.contains(top) || top.contains(semantic)) && textOf(semantic).length > textOf(top).length * 0.6) top = semantic;
  // Climb: if parent holds most of the same text plus more paragraphs, move up (lean toward more content).
  let node = top;
  for (let i = 0; i < 3 && node.parentElement && node.parentElement !== doc.body; i++) {
    const parent = node.parentElement;
    const pScore = scored.find((s) => s.el === parent);
    if (!pScore) break;
    const topScore = (scored.find((s) => s.el === node) || { score: 0 }).score;
    const grow = textOf(parent).length / Math.max(1, textOf(node).length);
    if (pScore.score > topScore && linkDensity(parent) < 0.3 && grow < 3) node = parent; else break;
  }
  top = node;
  const topScore = (scored.find((s) => s.el === top) || { score: 0 }).score;
  // Climb through wrappers that add (almost) no text of their own, so chunked layouts
  // (wrapper > chunk > wrapper > body) expose their sibling chunks for gathering.
  const topText = textOf(top).length;
  for (let i = 0; i < 6 && top.parentElement && top.parentElement !== doc.body; i++) {
    const parent = top.parentElement;
    if (textOf(parent).length <= topText + Math.min(300, Math.max(80, topText * 0.02))) top = parent; else break;
  }
  // Sibling gathering: pull in siblings that also score well (multi-section / chunked articles).
  const threshold = Math.max(10, topScore * 0.2);
  const parent = top.parentElement;
  if (!parent) return top;
  const bestInside = (el) => { let best = 0; for (const s of scored) { if (s.score > best && el.contains(s.el)) best = s.score; } return best; };
  const keep = [];
  for (const sib of Array.from(parent.children)) {
    if (sib === top) { keep.push(sib); continue; }
    let append = false;
    const sc = scored.find((s) => s.el === sib);
    let bonus = 0;
    if (classAndId(sib) && classAndId(sib) === classAndId(top)) bonus = topScore * 0.2;
    if (sc && sc.score + bonus >= threshold) append = true;
    else if (!sc && sib.children.length && bestInside(sib) + bonus >= threshold && linkDensity(sib) < 0.4) append = true;
    else if (proseBlock(sib)) append = true; // one-paragraph-per-div layouts (BBC, Healthline), lede chunks that score below the threshold
    else if (sib.tagName === 'P' || sib.tagName === 'FIGURE' || /^H[2-6]$/.test(sib.tagName) || sib.tagName === 'SPAN' || (sib.tagName === 'DIV' && Array.from(sib.children).every((c) => /^(P|SPAN|A|EM|STRONG|B|I|BR|UL|OL)$/.test(c.tagName)))) {
      const t = textOf(sib); const ld = linkDensity(sib);
      if ((t.length > 80 && ld < 0.25) || (t.length < 80 && t.length > 0 && ld === 0 && /\.( |$)/.test(t)) || sib.tagName === 'FIGURE') append = true;
    }
    if (append) keep.push(sib);
  }
  if (keep.length <= 1) return top;
  const wrap = doc.createElement('div');
  wrap.setAttribute('data-anyarticle', 'joined');
  for (const k of keep) wrap.appendChild(k.cloneNode(true));
  return wrap;
}

function cleanContent(root, title) {
  // Strip common non-content blocks inside the article.
  for (const el of Array.from(root.querySelectorAll('nav, aside, footer, form, [role="navigation"], [role="complementary"], [role="dialog"], .ad, .ads, .advert, .advertisement, .promo, .newsletter, .related, .related-posts, .share, .sharing, .social, .comments, #comments, .tags, .taglist, .breadcrumbs, .subscribe, .recirc, .read-more, .more-stories, .most-popular'))) {
    if (textOf(el).length < 1500 || el.tagName === 'FORM') el.remove();
  }
  for (const el of Array.from(root.querySelectorAll('div, section, ul, ol, table, aside, p, span'))) {
    if (!el.isConnected) continue;
    const s = classAndId(el);
    if (!s) continue;
    if (RE.strong.test(s) && el !== root && el.tagName !== 'P' && textOf(el).length < 2500 && el.querySelectorAll('p').length < 6) { logRemoval(el, 'clean-strong'); el.remove(); continue; }
    if (RE.unlikely.test(s) && !RE.maybe.test(s)) { if (textOf(el).length < 800) { logRemoval(el, 'clean-unlikely'); el.remove(); } continue; }
    if (RE.byline.test(s) && textOf(el).length < 200 && !el.querySelector('p')) { el.remove(); continue; }
  }
  // Remove leftover link-heavy lists/blocks (nav stragglers) — but keep short lists of links within prose.
  for (const el of Array.from(root.querySelectorAll('ul, ol, div, table'))) {
    if (!el.isConnected || el === root) continue;
    const t = textOf(el); if (!t) { if (!el.querySelector('img, video, iframe, picture')) el.remove(); continue; }
    const ld = linkDensity(el);
    const ps = el.querySelectorAll('p').length;
    if (ld > 0.6 && t.length < 1500 && ps < 2 && el.querySelectorAll('a').length >= 3) el.remove();
  }
  // Remove a duplicated title heading at the top.
  if (title) {
    const norm = (x) => SS.ws(x).toLowerCase().replace(/[^\w]+/g, ' ').trim();
    for (const h of Array.from(root.querySelectorAll('h1, h2'))) {
      if (norm(h.textContent) === norm(title) || (norm(title).length > 15 && norm(title).startsWith(norm(h.textContent)) && norm(h.textContent).length > 15)) { h.remove(); break; }
    }
  }
  // Big link-dense lists anywhere (language menus, category lists, tag clouds).
  for (const el of Array.from(root.querySelectorAll('ul, ol'))) {
    if (!el.isConnected) continue;
    const links = el.querySelectorAll('a').length;
    if (links >= 8 && linkDensity(el) > 0.7 && el.querySelectorAll('p').length === 0) el.remove();
  }
  for (const a of Array.from(root.querySelectorAll('a'))) { if (/^skip to /i.test(textOf(a))) a.remove(); }
  // UI affordance labels that leak into text: "hide caption", "toggle caption", "Press enter or click to view image in full size", "Advertisement".
  for (const el of Array.from(root.querySelectorAll('b, span, button, a, div, p, small, em, i'))) {
    if (!el.isConnected || el.children.length > 1) continue;
    const t = textOf(el);
    if (t.length < 90 && /^((hide|show|toggle|expand|collapse|enlarge) (caption|image|photo|picture)|press enter or click to (view|enlarge|expand)|click to (view|enlarge|expand)|tap to (view|enlarge|expand)|advertisement|sponsored content|open image in (new tab|full size|lightbox)|image \d+ of \d+|(zoom|view) (in|image))\b/i.test(t)) { el.remove(); }
  }
  // "Read more" / "Related" headings followed by a link list, anywhere in the body (inline recirculation blocks).
  for (const h of Array.from(root.querySelectorAll('h2, h3, h4, h5, h6, p, strong, b'))) {
    if (!h.isConnected || !TRAIL_HEADING.test(textOf(h)) || textOf(h).length > 40) continue;
    let next = h.nextElementSibling;
    if (!next && h.parentElement && h.parentElement !== root && h.parentElement.children.length === 1) next = h.parentElement.nextElementSibling;
    if (next && /^(UL|OL|DIV|P)$/.test(next.tagName) && linkDensity(next) > 0.7 && next.querySelectorAll('a').length >= 1 && textOf(next).length < 600) { next.remove(); h.remove(); }
  }
  trimEdges(root);
  // Drop empty paragraphs and spans, and elements containing only whitespace / pipes.
  for (const el of Array.from(root.querySelectorAll('p, div, span, li, h2, h3, h4'))) {
    if (!el.isConnected) continue;
    if (!textOf(el) && !el.querySelector('img, video, iframe, picture, br')) el.remove();
  }
  return root;
}

const TRAIL_HEADING = /^(more|related|recent|popular|trending|read next|next up|up next|read more|see also|see more|topics|tags|tagged|share|comments|subscribe|newsletter|like this|sponsored|recommended|latest|most read|you might also like|further reading|more from|more like this|explore more|about the author|the latest from|latest from|from our partners|editors?['’]? picks|what to read next|next article|previous article|related content|related articles|related stories|also on|read next|in this article|table of contents|jump to|listen to this article|watch next|more news|more stories|more videos|top stories|breaking news|artículos relacionados|relacionados|lee también|leer más|más noticias|lire aussi|à lire aussi|voir aussi|sur le même sujet|lesen sie auch|mehr zum thema|weiterlesen|leia mais|leia também|関連記事|相关阅读|関連)\b/i;
function isJunkEdge(el, leading) {
  const t = textOf(el);
  const media = el.querySelector('img, video, iframe, picture, figure') || /^(IMG|PICTURE|FIGURE|VIDEO|IFRAME)$/.test(el.tagName);
  if (!t) {
    if (!media) return true;
    // Lone avatars / logos / icons at the edges.
    const imgs = el.tagName === 'IMG' ? [el] : Array.from(el.querySelectorAll('img'));
    if (imgs.length && !el.querySelector('figure, picture, video, iframe')) {
      const iconish = (img) => {
        const w = parseFloat(img.getAttribute('width')) || 0;
        const hint = ((img.getAttribute('alt') || '') + ' ' + (img.getAttribute('src') || '') + ' ' + (img.getAttribute('class') || '') + ' ' + (el.getAttribute('class') || '')).toLowerCase();
        return (w > 0 && w < 120) || /avatar|logo|icon|badge|profile|facebook|twitter|linkedin|whatsapp|reddit|pinterest|telegram|email|share|print|reuse|rss|spinner|loading|placeholder/.test(hint);
      };
      if (imgs.every(iconish)) return true;
      if (el.tagName === 'TABLE' || el.tagName === 'UL' || el.tagName === 'OL') return true; // image-only tables/lists (podcast badges, app store buttons)
    }
    return false;
  }
  if (/^H[1-6]$/.test(el.tagName) && !/[a-z0-9]/i.test(t)) return true; // "..." menu headings
  const cls = classAndId(el);
  if (/author|\bbio\b|-bio|bio-|contributor|profile|byline|about-the-author|read-full-bio|avatar/i.test(cls) && t.length < 900 && el.querySelectorAll('p').length <= 4) return true; // author cards
  if (t.length < 700 && el.querySelector('img') && /\b(is|was) (a|an|the) [a-z -]{3,40}(writer|editor|reporter|journalist|author|correspondent|columnist|contributor|director|producer|critic|analyst)\b/i.test(t) && /\/(author|authors|profile|profiles|staff|people|contributors|writers|by)\//i.test(el.innerHTML)) return true; // "Jane is a senior editor…" with avatar + profile link
  const ld = el.tagName === 'A' ? 1 : linkDensity(el);
  const hasPara = !!el.querySelector('p');
  const nonLinkLen = t.length - Array.from(el.querySelectorAll('a')).reduce((n, a) => n + textOf(a).length, 0);
  const proseLike = /[.!?…”"]$/.test(t) && nonLinkLen > 40 && el.querySelectorAll('a').length <= 4; // a lede with a couple of links
  if (ld > 0.5 && t.length < 400 && !hasPara && !proseLike) return true;      // link stacks (nav, tags, prev/next)
  if (ld > 0.7 && t.length < 1500) return true;
  if (/^H[2-6]$/.test(el.tagName) && TRAIL_HEADING.test(t) && !leading) return true;
  if (!leading && t.length < 60 && /^(share|tags?|topics?|see more|read more|comments|related|like this)[:\s]*$/i.test(t)) return true;
  if (!leading && !/^H[1-6]$/.test(el.tagName) && !media && !hasPara && t.length < 30 && !/[.!?…”"]$/.test(t)) return true; // "watch now", "Like", "Advertisement"
  if (!leading && el.tagName === 'HR') return true;
  if (leading && !/^H[1-6]$/.test(el.tagName) && !media && !hasPara && t.length < 60 && !/[.!?…”"]$/.test(t)) return true; // "3 min read", "Follow", dates, kickers
  if (leading && t.length < 60 && /^(advertisement|sponsored|listen|share|save|bookmark|story text|press enter)/i.test(t)) return true;
  if (leading && t.length < 240 && /^(this is read by an automated voice|getting your .{0,20}audio player ready|listen to this (article|story)|hear this (article|story)|audio (player|version)|play audio|read aloud|\d+ min(ute)? (read|listen))/i.test(t)) return true; // audio-player preambles
  if (leading && t.length < 300 && !hasPara && /\b(sign up for|subscribe to|get the .{0,40}(newsletter|briefing)|delivered to your inbox|in your inbox)\b/i.test(t) && /\b(newsletter|inbox|sign up|subscribe)\b/i.test(t)) return true; // newsletter CTA as first paragraph
  if (leading && !hasPara && t.length < 320 && /^(by|von|par|por|di|door|av)\s/i.test(t) && (el.querySelector('a') || RE.byline.test(classAndId(el)) || t.length < 120)) return true; // "By Jane Doe, a deputy editor…"
  if (leading && !hasPara && t.length < 80 && /^(updated|published|posted|last updated)?\s*[:\-–]?\s*(\d{1,2}[./-]\d{1,2}[./-]\d{2,4}|\d{4}-\d{2}-\d{2}|[a-z]{3,9}\.? \d{1,2},? \d{4}|\d{1,2} [a-z]{3,9}\.? \d{4})/i.test(t)) return true; // date lines
  if (leading && !hasPara && RE.byline.test(classAndId(el)) && t.length < 200 && !/[.!?]\s+\S+.*[.!?]/.test(t)) return true;
  return false;
}
const ATOMIC = /^(P|H[1-6]|UL|OL|PRE|BLOCKQUOTE|TABLE|FIGURE|IMG|PICTURE|VIDEO|IFRAME|HR|DL)$/;
function isAtomicBlock(el) {
  if (ATOMIC.test(el.tagName)) return true;
  return !Array.from(el.children).some((c) => DIV_TO_P.has(c.tagName) || c.tagName.includes('-'));
}
function atomicBlocks(root) {
  const out = [];
  const walk = (el) => { for (const c of Array.from(el.children)) { if (isAtomicBlock(c)) out.push(c); else walk(c); } };
  walk(root);
  return out;
}
function hasInlineText(el) { return Array.from(el.childNodes).some((n) => n.nodeType === 3 && n.nodeValue.trim()); }
function removeWithEmptyAncestors(el, root) {
  let p = el.parentElement; el.remove();
  while (p && p !== root && !textOf(p) && !p.querySelector('img, video, iframe, picture, figure')) { const n = p.parentElement; p.remove(); p = n; }
}
function trimSide(root, leading) {
  let skip = 0; // leading: headings / hero figures we step over to reach bylines, kickers, dates behind them
  for (let guard = 0; guard < 30; guard++) {
    const blocks = atomicBlocks(root);
    if (blocks.length <= skip) return;
    const el = leading ? blocks[skip] : blocks[blocks.length - 1];
    const inlineish = !ATOMIC.test(el.tagName) && !/^(DIV|SECTION|ARTICLE|ASIDE|HEADER|FOOTER|NAV|MAIN|LI|TD|TH|TR|DD|DT)$/.test(el.tagName);
    if (inlineish && el.parentElement && el.parentElement !== root && hasInlineText(el.parentElement)) return; // part of a sentence
    if (!isJunkEdge(el, leading)) {
      if (leading && skip < 3 && (/^H[1-6]$/.test(el.tagName) || /^(FIGURE|PICTURE|IMG)$/.test(el.tagName) || (!textOf(el) && el.querySelector('img, picture')))) { skip++; continue; }
      return;
    }
    removeWithEmptyAncestors(el, root);
  }
}
function trimEdges(root) {
  trimSide(root, true);
  trimSide(root, false);
}

function firstLargeImage(root, url) {
  for (const img of root.querySelectorAll('img, picture')) {
    if (img.tagName === 'IMG' && SS.isTrackingImage(img)) continue;
    const m = SS.imgModel(img, url);
    if (!m) continue;
    const w = m.size ? m.size.w : 0;
    if (!m.size || w >= 300) return m.url;
  }
  return undefined;
}

// ---- main
const meta = SS.docMeta(dom, url);
const doc = dom;
if (!doc.body) return SS.failure('no body');

// Some pages ship the article body as JSON-LD articleBody (AMP/paywall hybrids); use as last resort.
const ldBody = meta.ld && typeof meta.ld.articleBody === 'string' && meta.ld.articleBody.length > 500 ? meta.ld.articleBody : null;

prepare(doc);
const scored = scoreCandidates(doc);
const pathOf = (el) => { const parts = []; while (el && el.tagName !== 'BODY') { let s = el.tagName.toLowerCase(); const c = (el.getAttribute('class') || '').split(/\s+/).filter(Boolean).slice(0, 2).join('.'); if (el.id) s += '#' + el.id; else if (c) s += '.' + c; parts.unshift(s); el = el.parentElement; } return parts.slice(-4).join(' > '); };
for (const s of scored.slice(0, 5)) SS.log('candidate', Math.round(s.score), pathOf(s.el), 'text=' + textOf(s.el).length);
let top = pickTop(doc, scored);
if (top) SS.log('picked', pathOf(top), 'text=' + textOf(top).length);
function dropHeroFromDom(root, heroUrl) {
  if (!heroUrl) return;
  for (const img of Array.from(root.querySelectorAll('img, picture'))) {
    const m = SS.imgModel(img, url);
    if (!m || !(SS.sameImage ? SS.sameImage(m.url, heroUrl) : SS.normalizeImageUrl(m.url) === SS.normalizeImageUrl(heroUrl))) continue;
    let fig = img.closest('figure');
    if (!fig) { let a = img.parentElement; while (a && a !== root && a.querySelectorAll('img').length <= 1 && !a.querySelector('p') && textOf(a).length < 400) { fig = a; a = a.parentElement; } }
    // The figure held only the hero: keep a real caption as text, drop a mere credit line.
    const wrapper = img.closest('figure, picture') || img;
    const cap = fig ? textOf(fig) : '';
    if (fig && fig.querySelectorAll('img, video, iframe').length <= 1 && (cap.length < 140 || /^(photo|image|picture|illustration|credit|source|courtesy|getty|©|\(?bild)/i.test(cap) || /(getty|reuters|afp|ap photo|shutterstock|courtesy|via |credit)/i.test(cap) && cap.length < 260)) { fig.remove(); }
    else wrapper.remove();
    break;
  }
}
if (top) { top = top.cloneNode(true); dropHeroFromDom(top, meta.heroImage); }
let content = top ? cleanContent(top, meta.title) : null;
let markdown = content ? SS.toMarkdown(content, { baseUrl: url, dropHeroUrl: meta.heroImage }) : '';
SS.log('anyarticle: picked text=' + (top ? textOf(top).length : 0), 'cleaned text=' + (content ? textOf(content).length : 0), 'markdown=' + markdown.length);

// Sanity: too short? Try the whole body cleaned (better too much than too little), then JSON-LD.
const picked = markdown.replace(/!\[[^\]]*\]\([^)]*\)/g, '').trim().length;
if (picked < 700) {
  const bodyClean = cleanContent(doc.body.cloneNode(true), meta.title);
  const md2 = SS.toMarkdown(bodyClean, { baseUrl: url, dropHeroUrl: meta.heroImage });
  // Recipe/list pages: the scorer only sees <p>s, so the "body" can be a fraction of the page. Better too much than too little,
  // but only when the whole page is still article-sized.
  if (md2.length > markdown.length * 1.5 && md2.length < (picked < 250 ? 60000 : 12000)) { markdown = md2; SS.log('anyarticle: fell back to cleaned body'); }
}
if (markdown.replace(/!\[[^\]]*\]\([^)]*\)/g, '').trim().length < 150 && ldBody) {
  markdown = ldBody.split(/\n{2,}|(?<=\.)\s{2,}/).map((p) => p.trim()).filter(Boolean).join('\n\n');
  SS.log('anyarticle: used JSON-LD articleBody');
}
if (markdown.replace(/!\[[^\]]*\]\([^)]*\)/g, '').trim().length < 100) return SS.failure('anyarticle: could not find article content');

let hero = meta.heroImage;
if (!hero && content) { hero = firstLargeImage(content, url); if (hero) markdown = SS.toMarkdown(content, { baseUrl: url, dropHeroUrl: hero }); }

const title = SS.cleanTitle(meta.title || SS.text(doc.querySelector('h1')) || SS.text(doc.querySelector('title')), [meta.siteName, SS.host(url)]);
return SS.success([SS.article({ title, markdown, heroImage: hero, author: meta.author, publishedAt: meta.publishedAt, excerpt: meta.excerpt })]);
