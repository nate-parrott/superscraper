const meta = SS.docMeta(document, url);
const imgs = Array.from(document.querySelectorAll('article img[src*="cdninstagram"], main img[src*="cdninstagram"], div[role="dialog"] img[src*="cdninstagram"]'))
  .filter((i) => !/t51\.2885-19|s150x150|s320x320/.test(i.getAttribute('src') || '') && !/profile picture/i.test(i.getAttribute('alt') || '') && (i.naturalWidth || i.width || 400) > 200)
  .map((i) => i.getAttribute('src')).filter(Boolean);
const capEl = document.querySelector('article h1, article ul li h2 + div span, article ul li div div span[dir="auto"], h1');
let caption = capEl ? SS.ws(capEl.textContent) : '';
if (!caption) caption = (meta.excerpt || '').replace(/^\d[\d,.KM]* likes?, \d[\d,.KM]* comments? - /i, '').replace(/^[^:]+ on [A-Z][a-z]+ \d+, \d{4}: /, '').replace(/^"|"$/g, '');
if (!imgs.length && !caption) {
  if (document.querySelector('input[name="username"]')) return SS.needsSignIn();
  return SS.loading();
}
const hero = imgs[0] || meta.heroImage;
let md = caption;
for (const im of imgs.slice(1, 10)) md += `\n\n![](${im})`;
const author = (meta.title || '').split(' on Instagram')[0] || undefined;
return SS.success([SS.article({ title: author ? author + ' on Instagram' : 'Instagram post', markdown: md, heroImage: hero, author, publishedAt: meta.publishedAt })]);
