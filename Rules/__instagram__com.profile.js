const links = Array.from(document.querySelectorAll('a[href*="/p/"], a[href*="/reel/"]')).filter((a) => a.querySelector('img'));
if (!links.length) {
  if (document.querySelector('input[name="username"]') || /log in to see|login/i.test(location.pathname)) return SS.needsSignIn();
  if (/page isn.t available|sorry/i.test(document.body.innerText || '') && !document.querySelector('header')) return SS.failure('profile unavailable');
  return SS.loading();
}
const handle = (location.pathname.split('/').filter(Boolean)[0] || '');
const items = [];
for (const a of links) {
  const href = SS.absUrl(a.getAttribute('href'), url);
  const img = a.querySelector('img');
  const alt = img ? (img.getAttribute('alt') || '') : '';
  const src = img ? img.getAttribute('src') : null;
  const isReel = /\/reel\//.test(href);
  // Alt text is "Photo by X on DATE. May be an image of ...": use the descriptive part as text.
  let caption = alt.replace(/^(Photo|Video|Photo shared|Reel) by [^.]+ on [^.]+\.\s*/i, '').replace(/^May be (an image|a graphic|a video) of\s*/i, '').replace(/\.$/, '');
  if (caption.length < 12 || /^(text|\d+ people)$/i.test(caption)) caption = alt.replace(/\.\s*May be.*$/i, '');
  const dateMatch = alt.match(/ on ([A-Z][a-z]+ \d{1,2}, \d{4})/);
  items.push({ id: href, url: href, mainText: caption ? caption : (isReel ? 'Reel' : 'Post'), secondaryText: isReel ? 'Reel' : undefined, images: src ? [{ url: src, estSize: 'large' }] : [], commentsUrl: href, publishedAt: dateMatch ? SS.isoDate(dateMatch[1]) : undefined, author: handle });
}
const h = document.querySelector('header h2, header h1, header span[title]');
return SS.success([SS.listing(SS.dedupe(items), { title: h ? SS.ws(h.textContent) : handle })]);
