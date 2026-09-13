const meta = SS.docMeta(dom, url);
const parts = Array.from(dom.querySelectorAll('.article__body .body__inner-container, .body__inner-container'));
const body = dom.createElement('div');
const seen = new Set();
for (const p of parts) { if (seen.has(p)) continue; seen.add(p); body.appendChild(p.cloneNode(true)); }
if (!body.children.length) return SS.failure('vanityfair: no .body__inner-container');
const clean = SS.clean(body, ['aside', '[class*="newsletter"]', '[class*="recirc"]', '[class*="Recirc"]', '[class*="callout"]', '[data-testid*="Recirc"]', '.ad', '[class*="AdWrapper"]']);
const md = SS.toMarkdown(clean, {baseUrl: url, dropHeroUrl: meta.heroImage});
SS.log('vanityfair: parts=' + parts.length + ' md=' + md.length);
if (md.length < 200) return SS.failure('vanityfair: body too short');
return SS.success([SS.article({title: SS.cleanTitle(meta.title, 'Vanity Fair'), markdown: md, heroImage: meta.heroImage, author: meta.author, publishedAt: meta.publishedAt, excerpt: meta.excerpt})]);
