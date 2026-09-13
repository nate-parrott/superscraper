const handle0 = (location.pathname.split('/').filter(Boolean)[0] || '');
// Preferred: Instagram's own profile JSON (same-origin fetch, so the page's cookies apply) — it carries real captions, dates and counts.
if (handle0 && !window.__ssIgApiTried) {
  window.__ssIgApiTried = true;
  try {
    const r = await fetch('https://www.instagram.com/api/v1/users/web_profile_info/?username=' + encodeURIComponent(handle0), { headers: { 'x-ig-app-id': '936619743392459', 'x-requested-with': 'XMLHttpRequest' }, credentials: 'include' });
    if (r.ok) {
      const j = await r.json();
      const user = j && j.data && j.data.user;
      const edges = (user && user.edge_owner_to_timeline_media && user.edge_owner_to_timeline_media.edges) || [];
      if (edges.length) {
        const items = edges.map(({ node: n }) => {
          const code = n.shortcode; const href = 'https://www.instagram.com/' + (n.is_video && n.product_type === 'clips' ? 'reel/' : 'p/') + code + '/';
          const cap = ((n.edge_media_to_caption && n.edge_media_to_caption.edges[0]) || { node: {} }).node.text || '';
          const images = [];
          const kids = (n.edge_sidecar_to_children && n.edge_sidecar_to_children.edges) || [];
          for (const k of kids) images.push({ url: k.node.display_url, size: k.node.dimensions ? { w: k.node.dimensions.width, h: k.node.dimensions.height } : undefined, estSize: 'large' });
          if (!images.length && n.display_url) images.push({ url: n.display_url, size: n.dimensions ? { w: n.dimensions.width, h: n.dimensions.height } : undefined, estSize: 'large' });
          return { id: code, url: href, mainText: SS.ws(cap) || (n.is_video ? 'Video' : 'Post'), secondaryText: n.is_video ? 'Video' : undefined, images, commentsUrl: href, commentsCount: n.edge_media_to_comment ? n.edge_media_to_comment.count : undefined, upvotesCount: n.edge_liked_by ? n.edge_liked_by.count : undefined, publishedAt: n.taken_at_timestamp ? new Date(n.taken_at_timestamp * 1000).toISOString() : undefined, author: handle0 };
        });
        SS.log('instagram: ' + items.length + ' posts via web_profile_info');
        return SS.success([SS.listing(items, { title: user.full_name || handle0 })]);
      }
    } else SS.log('instagram: web_profile_info ' + r.status);
  } catch (e) { SS.log('instagram: web_profile_info failed: ' + e); }
}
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
