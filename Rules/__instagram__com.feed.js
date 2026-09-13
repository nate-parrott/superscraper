// Instagram home feed (signed in). Posts render as <article> blocks; captions live in the first
// text span after the header. Scroll a little so more than the first screen is present.
if (document.querySelector('input[name="username"]') || /\/accounts\/login/.test(location.pathname)) return SS.needsSignIn();
const arts = Array.from(document.querySelectorAll('article'));
if (!arts.length) return SS.loading();
if (!window.__ssIgScrolled) { window.__ssIgScrolled = 1; window.scrollTo(0, document.body.scrollHeight); await SS.sleep(1500); window.scrollTo(0, document.body.scrollHeight); await SS.sleep(1500); }
const items = [];
for (const art of Array.from(document.querySelectorAll('article'))) {
  const link = Array.from(art.querySelectorAll('a[href*="/p/"], a[href*="/reel/"]')).find((a) => /\/(p|reel)\/[\w-]+\/?$/.test(a.getAttribute('href') || ''));
  if (!link) continue;
  const href = SS.absUrl(link.getAttribute('href'), 'https://www.instagram.com');
  const id = (href.match(/\/(?:p|reel)\/([\w-]+)/) || [])[1] || href;
  const header = art.querySelector('header');
  const authorLink = header ? header.querySelector('a[href^="/"][role="link"], a[href^="/"]') : null;
  const author = authorLink ? (authorLink.getAttribute('href') || '').replace(/\//g, '') : undefined;
  // Caption: the longest text span that is not the header, not a comment ("View all N comments"), not the timestamp.
  const spans = Array.from(art.querySelectorAll('h1, span[dir="auto"]')).filter((s) => !s.closest('header') && !s.querySelector('span[dir="auto"]'));
  let caption = '';
  for (const s of spans) { const t = SS.ws(s.textContent); if (t.length > caption.length && !/^(view all \d+ comments?|\d+ likes?|liked by|add a comment|see translation)/i.test(t) && !/^\d+[hdwm]$/.test(t)) caption = t; }
  if (author && caption.startsWith(author)) caption = SS.ws(caption.slice(author.length));
  const images = [];
  for (const img of art.querySelectorAll('img[src*="cdninstagram"], img[src*="fbcdn"]')) { if (img.closest('header') || (img.getAttribute('alt') || '').match(/profile picture/i)) continue; const src = img.getAttribute('src'); if (src && !images.some((i) => i.url === src)) images.push({ url: src, estSize: 'large' }); }
  const video = art.querySelector('video[poster]'); if (video && !images.length) images.push({ url: video.getAttribute('poster'), estSize: 'large' });
  const timeEl = art.querySelector('time[datetime]');
  const likes = Array.from(art.querySelectorAll('a[href$="/liked_by/"], section span')).map((e) => SS.ws(e.textContent)).find((t) => /\d[\d,.]*[kKmM]? likes?/i.test(t));
  items.push({ id, url: href, mainText: caption || (video ? 'Video' : 'Post'), images, commentsUrl: href, author, publishedAt: timeEl ? timeEl.getAttribute('datetime') : undefined, upvotesCount: likes ? SS.parseCount(likes) : undefined });
}
if (!items.length) return SS.loading();
return SS.success([SS.listing(SS.dedupe(items), { title: 'Instagram' })]);
