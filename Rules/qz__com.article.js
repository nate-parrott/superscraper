const chunks = Array.from(dom.querySelectorAll('div[hidden][id^="S:"]'))
  .sort((a, b) => parseInt(a.id.slice(2), 16) - parseInt(b.id.slice(2), 16));
const body = dom.createElement('div');
for (const c of chunks) {
  for (const rt of Array.from(c.querySelectorAll('.payload-richtext.prose'))) body.appendChild(rt.cloneNode(true));
}
if (!body.children.length) {
  for (const rt of Array.from(dom.querySelectorAll('.payload-richtext.prose'))) body.appendChild(rt.cloneNode(true));
}
const meta = SS.docMeta(dom, url);
const md = SS.toMarkdown(body, {baseUrl: url, dropHeroUrl: meta.heroImage});
SS.log('qz: chunks=' + chunks.length + ' blocks=' + body.children.length + ' md=' + md.length);
if (md.length < 200) return SS.failure('qz: no article body');
return SS.success([SS.article({title: SS.cleanTitle(meta.title, 'Quartz'), markdown: md, heroImage: meta.heroImage, author: meta.author, publishedAt: meta.publishedAt, excerpt: meta.excerpt})]);
