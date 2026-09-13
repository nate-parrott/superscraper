const meta = SS.docMeta(dom, url);
let body = dom.querySelector('.b-article-body');
let title = meta.title;
let author = meta.author;
if (!body) {
  // "Cheat sheet" pages stack many short items; find ours by the URL slug.
  const slug = url.replace(/[?#].*$/, '').replace(/\/+$/, '').split('/').pop();
  const anchor = dom.getElementById(slug) || dom.querySelector('[data-id="' + slug + '"]');
  const item = anchor && anchor.closest('article, .cheatsheet__cheatsheet-articles-container__item');
  if (item) {
    body = item.querySelector('.article-container__article--body, article[class*="article--body"]');
    title = anchor.getAttribute('data-title') || SS.text(item.querySelector('.article-container__headline')) || title;
    author = SS.text(item.querySelector('.author-info--single-author__author-name')) || author;
  }
}
if (!body) return SS.failure('dailybeast: no article body');
const clean = SS.clean(body, ['.b-share-bar', '.jwplayer', '.ad-container', '[class*="newsletter"]', '[class*="related"]', 'aside']);
const md = SS.toMarkdown(clean, {baseUrl: url, dropHeroUrl: meta.heroImage});
SS.log('dailybeast: md=' + md.length);
if (md.length < 100) return SS.failure('dailybeast: body too short');
return SS.success([SS.article({title: SS.cleanTitle(title, 'The Daily Beast'), markdown: md, heroImage: meta.heroImage, author: author, publishedAt: meta.publishedAt, excerpt: meta.excerpt})]);
