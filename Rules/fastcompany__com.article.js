// The static page only contains the first content chunk (the rest sits behind an
// "Expand to continue reading" button), but the full post is in the Next.js RSC
// payload: self.__next_f.push([1,"<id>:[...,{\"post\":{...,\"content\":[[html,...],...]}}]"]).
function findPost(node, depth) {
  if (!node || typeof node !== 'object' || depth > 12) return null;
  if (Array.isArray(node.content) && typeof node.slug === 'string' && node.title) return node;
  for (const k of Object.keys(node)) { const r = findPost(node[k], depth + 1); if (r) return r; }
  return null;
}
let post = null;
const scripts = Array.from(dom.querySelectorAll('script')).filter((s) => (s.textContent || '').includes('__next_f.push'));
for (const s of scripts) {
  const m = /__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)/.exec(s.textContent);
  if (!m || !m[1].includes('\\"content\\":')) continue;
  let payload;
  try { payload = JSON.parse('"' + m[1] + '"'); } catch (e) { continue; }
  for (const line of payload.split('\n')) {
    const lm = /^[0-9a-f]+:(.*)$/.exec(line);
    if (!lm || !lm[1].includes('"content":')) continue;
    try { post = findPost(JSON.parse(lm[1]), 0); } catch (e) { continue; }
    if (post) break;
  }
  if (post) break;
}
const meta = SS.docMeta(dom, url);
let bodyHtml = '';
if (post) {
  const parts = [];
  const walk = (x) => { if (typeof x === 'string') parts.push(x); else if (Array.isArray(x)) x.forEach(walk); };
  walk(post.content);
  bodyHtml = parts.join('\n');
}
if (!bodyHtml) {
  const el = dom.querySelector('article.article-container, article');
  if (!el) return SS.failure('fastcompany: no post payload or article element');
  SS.log('fastcompany: RSC post not found, falling back to DOM (may be truncated)');
  bodyHtml = SS.clean(el, ['.readMoreBtn', '.ad-container', '[data-testid="ad-container"]']).innerHTML;
}
const wrap = dom.createElement('div');
wrap.innerHTML = bodyHtml;
// Trailing "More ... coverage from Fast Company" heading + link list, and the Premium sign-up line.
for (const h of Array.from(wrap.querySelectorAll('h2, h3'))) {
  if (/^More .{0,40}(coverage|from)/i.test(SS.text(h))) { let n = h; while (n) { const next = n.nextElementSibling; n.remove(); n = next; } break; }
}
for (const p of Array.from(wrap.querySelectorAll('p'))) {
  if (/Fast Company Premium|Sign up to receive this newsletter/i.test(SS.text(p)) && p.querySelector('a')) p.remove();
}
const md = SS.toMarkdown(wrap, {baseUrl: url, dropHeroUrl: meta.heroImage});
SS.log('fastcompany: post=' + !!post + ' md=' + md.length);
if (md.length < 200) return SS.failure('fastcompany: body too short');
return SS.success([SS.article({title: SS.cleanTitle((post && post.title) || meta.title, 'Fast Company'), markdown: md, heroImage: meta.heroImage, author: meta.author, publishedAt: meta.publishedAt, excerpt: meta.excerpt})]);
