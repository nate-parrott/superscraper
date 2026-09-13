function xIsSignedOut() {
  if (document.querySelector('[data-testid="AppTabBar_Profile_Link"], [data-testid="SideNav_AccountSwitcher_Button"], a[href="/compose/post"]')) return false;
  if (document.querySelector('[data-testid="loginButton"], a[href="/login"], a[href="/i/flow/login"], [data-testid="signupButton"], a[href="/i/flow/signup"], a[href*="onboarding/web?mode=login"]')) return true;
  const landing = (document.body && document.body.innerText) || '';
  if (!document.querySelector('article[data-testid="tweet"]') && /continue with (google|apple|phone)/i.test(landing) && /email or username/i.test(landing)) return true; // anonymous x.com landing page
  const t = (document.body && document.body.innerText) || '';
  return /\bLog in\b/.test(t) && /\bSign up\b/i.test(t) && !document.querySelector('article[data-testid="tweet"]');
}
function xTweetToItem(art) {
  const q = (s) => art.querySelector(s);
  const qa = (s) => Array.from(art.querySelectorAll(s));
  const timeEl = q('time[datetime]');
  const link = timeEl ? timeEl.closest('a[href*="/status/"]') : qa('a[href*="/status/"]').find((a) => /\/status\/\d+$/.test(a.getAttribute('href')));
  const href = link ? SS.absUrl(link.getAttribute('href').replace(/\/(photo|video)\/\d+$/, ''), 'https://x.com') : null;
  if (!href) return null;
  const id = (href.match(/status\/(\d+)/) || [])[1] || href;
  const userBlock = q('[data-testid="User-Name"]');
  let name = '', handle = '';
  if (userBlock) { const spans = Array.from(userBlock.querySelectorAll('span')).map((s) => SS.ws(s.textContent)).filter(Boolean); name = spans[0] || ''; handle = spans.find((s) => s.startsWith('@')) || ''; }
  const textEl = q('[data-testid="tweetText"]');
  const text = textEl ? Array.from(textEl.childNodes).map((n) => n.nodeType === 3 ? n.nodeValue : (n.tagName === 'IMG' ? (n.getAttribute('alt') || '') : n.textContent)).join('') : '';
  const item = { id, url: href, mainText: SS.ws(text), commentsUrl: href, images: [], author: name ? `${name} ${handle}`.trim() : handle || undefined, publishedAt: timeEl ? timeEl.getAttribute('datetime') : undefined };
  for (const img of qa('[data-testid="tweetPhoto"] img')) { const src = (img.getAttribute('src') || '').replace(/&name=\w+/, '&name=large').replace(/\?format=(\w+)&name=\w+/, '?format=$1&name=large'); if (src && !item.images.some((i) => i.url === src)) item.images.push({ url: src, estSize: 'large' }); }
  const video = q('[data-testid="videoPlayer"] video, video');
  if (video && video.getAttribute('poster') && !item.images.length) item.images.push({ url: video.getAttribute('poster'), estSize: 'large' });
  const card = q('[data-testid="card.wrapper"]');
  if (card) { const a = card.querySelector('a[href]'); const t = SS.ws(card.textContent).slice(0, 200); const im = card.querySelector('img'); if (a) item.embed = { text: t, url: SS.absUrl(a.getAttribute('href'), 'https://x.com'), image: im ? { url: im.getAttribute('src') } : undefined }; }
  const quote = qa('[data-testid="tweet"] [data-testid="tweetText"]').length > 1 ? null : q('div[role="link"][tabindex="0"]');
  if (quote && !item.embed) { const qt = quote.querySelector('[data-testid="tweetText"]'); const qu = quote.querySelector('[data-testid="User-Name"]'); if (qt) item.embed = { text: `${qu ? SS.ws(qu.textContent).split('@')[0].trim() + ': ' : ''}${SS.ws(qt.textContent)}`, url: href }; }
  const counts = {}; for (const b of qa('[data-testid="reply"], [data-testid="like"], [data-testid="retweet"]')) { const label = b.getAttribute('aria-label') || ''; const n = SS.parseCount(label); if (/repl/i.test(label)) counts.reply = n; if (/like/i.test(label)) counts.like = n; }
  if (counts.reply != null) item.commentsCount = counts.reply; if (counts.like != null) item.upvotesCount = counts.like;
  const social = q('[data-testid="socialContext"]'); if (social) item.secondaryText = SS.ws(social.textContent);
  return item;
}

const arts = Array.from(document.querySelectorAll('article[data-testid="tweet"]'));
if (!arts.length) { if (xIsSignedOut()) return SS.needsSignIn(); return SS.loading(); }
const main = arts.find((a) => a.querySelector('[data-testid="tweetText"]') && a.querySelector('time') && a.querySelector('time').closest('a') == null) || arts[0];
const mainItem = xTweetToItem(main) || xTweetToItem(arts[0]);
const comments = [];
for (const a of arts) {
  if (a === main) continue;
  const it = xTweetToItem(a); if (!it) continue;
  comments.push({ id: it.id, author: it.author, markdown: it.mainText + (it.images.length ? '\n\n' + it.images.map((i) => `![](${i.url})`).join('\n') : ''), url: it.url, depth: 0, upvotesCount: it.upvotesCount, publishedAt: it.publishedAt });
}
return SS.success([SS.comments(comments, { title: mainItem ? mainItem.mainText.slice(0, 80) : undefined })]);
