let posts = Array.from(document.querySelectorAll('shreddit-post'));
if (!posts.length) {
  if (/blocked|access denied|too many requests/i.test(document.title) || document.querySelector('shreddit-blocked')) return SS.failure('reddit blocked the request');
  return SS.loading();
}
// The first poll often sees only the first few server-rendered posts; give the feed a few polls to fill in (and nudge lazy loading).
window.__ssRedditPolls = (window.__ssRedditPolls || 0) + 1;
if (posts.length < 10 && window.__ssRedditPolls < 5) { window.scrollTo(0, Math.min(document.body.scrollHeight, 2500 * window.__ssRedditPolls)); await SS.sleep(600); posts = Array.from(document.querySelectorAll('shreddit-post')); if (posts.length < 10) return SS.loading(); }
const items = posts.map((p) => {
  const a = (n) => p.getAttribute(n);
  const permalink = SS.absUrl(a('permalink'), url);
  const type = a('post-type') || '';
  const item = { id: a('id') || permalink, url: permalink, mainText: a('post-title'), commentsUrl: permalink, commentsCount: SS.parseCount(a('comment-count')), upvotesCount: SS.parseCount(a('score')), author: a('author') || undefined, publishedAt: SS.isoDate(a('created-timestamp')), images: [] };
  const sub = a('subreddit-prefixed-name');
  const domain = a('domain');
  item.secondaryText = [sub, domain && !/reddit\.com|redd\.it/.test(domain) ? domain : null, type === 'text' ? 'self' : null].filter(Boolean).join(' · ') || undefined;
  const href = a('content-href');
  if (type === 'link' && href && !/reddit\.com/.test(href)) item.url = href; // external link posts open the link; comments stay on reddit
  // Media: gallery/images/video previews.
  for (const img of p.querySelectorAll('img[src*="preview.redd.it"], img[src*="i.redd.it"], img[src*="external-preview.redd.it"], faceplate-img[src*="redd.it"]')) {
    const src = img.getAttribute('src'); if (!src || item.images.some((i) => i.url === src)) continue;
    const w = parseFloat(img.getAttribute('width')) || 0, h = parseFloat(img.getAttribute('height')) || 0;
    item.images.push({ url: src, size: w && h ? { w, h } : undefined, estSize: w >= 300 || !w ? 'large' : 'small' });
  }
  if (type === 'image' && href && /redd\.it|imgur/.test(href) && !item.images.length) item.images.push({ url: href, estSize: 'large' });
  const body = p.querySelector('[slot="text-body"]');
  if (body) {
    const md = SS.toMarkdown(body, { baseUrl: url });
    if (md.trim()) item.fullArticleContent = { title: item.mainText || '', markdown: md, author: item.author, publishedAt: item.publishedAt };
  }
  if (href && /v\.redd\.it|youtube\.com|youtu\.be|streamable/.test(href) && !item.embed) item.embed = { text: 'Video', url: href, image: item.images[0] };
  return item;
});
const title = (document.querySelector('shreddit-subreddit-header') || {}).getAttribute ? document.querySelector('shreddit-subreddit-header').getAttribute('display-name') : null;
return SS.success([SS.listing(SS.dedupe(items), { title: title || SS.cleanTitle(document.title, 'Reddit') || undefined })]);
