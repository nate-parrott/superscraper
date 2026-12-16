const handle0 = (location.pathname.split('/').filter(Boolean)[0] || '');
// Instagram media ids encode their creation time: (pk >> 23) + Instagram's epoch (ms).
function pkDate(pk) { try { const ms = Number(BigInt(pk) >> 23n) + 1314220021721; return ms > 1.3e12 ? new Date(ms).toISOString() : undefined; } catch (e) { return undefined; } }
function nodeToItem(n, handle) {
  const code = n.code; if (!code) return null;
  const isVideo = n.media_type === 2 || n.is_video === true;
  const isReel = n.product_type === 'clips';
  const href = 'https://www.instagram.com/' + (isReel ? 'reel/' : 'p/') + code + '/';
  let cap = '';
  if (n.caption && typeof n.caption === 'object') cap = n.caption.text || '';
  else if (n.edge_media_to_caption && n.edge_media_to_caption.edges && n.edge_media_to_caption.edges[0]) cap = n.edge_media_to_caption.edges[0].node.text || '';
  const images = [];
  const kids = (n.edge_sidecar_to_children && n.edge_sidecar_to_children.edges) || [];
  for (const k of kids) images.push({ url: k.node.display_url, size: k.node.dimensions ? { w: k.node.dimensions.width, h: k.node.dimensions.height } : undefined, estSize: 'large' });
  const display = n.display_uri || n.display_url || (n.image_versions2 && n.image_versions2.candidates && n.image_versions2.candidates[0] && n.image_versions2.candidates[0].url);
  if (!images.length && display) images.push({ url: display, size: n.dimensions ? { w: n.dimensions.width, h: n.dimensions.height } : undefined, estSize: 'large' });
  const acc = n.accessibility_caption || '';
  const dateMatch = acc.match(/ on ([A-Z][a-z]+ \d{1,2}, \d{4})/);
  const publishedAt = n.taken_at_timestamp ? new Date(n.taken_at_timestamp * 1000).toISOString() : n.taken_at ? new Date(n.taken_at * 1000).toISOString() : (pkDate(n.pk || n.id) || (dateMatch ? SS.isoDate(dateMatch[1]) : undefined));
  const kind = isReel ? 'Reel' : isVideo ? 'Video' : (n.carousel_media_count > 1 ? n.carousel_media_count + ' photos' : undefined);
  return { id: code, url: href, mainText: SS.ws(cap) || kind || 'Post', secondaryText: kind, images, commentsUrl: href, commentsCount: n.edge_media_to_comment ? n.edge_media_to_comment.count : n.comment_count, upvotesCount: n.edge_liked_by ? n.edge_liked_by.count : n.like_count, publishedAt, author: (n.user && n.user.username) || (n.owner && n.owner.username) || handle };
}
// Preferred: the timeline Instagram embeds in the page (relay preloaded data, present anonymously) — real captions.
{
  let edges = null;
  for (const s of document.querySelectorAll('script[type="application/json"]')) {
    const t = s.textContent || '';
    if (!t.includes('"caption"') || !t.includes('"code"')) continue;
    let j; try { j = JSON.parse(t); } catch (e) { continue; }
    (function walk(o) {
      if (edges || !o || typeof o !== 'object') return;
      if (Array.isArray(o)) { if (o.length && o[0] && o[0].node && o[0].node.code && ('caption' in o[0].node || 'edge_media_to_caption' in o[0].node)) { edges = o; return; } o.forEach(walk); return; }
      for (const k in o) walk(o[k]);
    })(j);
    if (edges) break;
  }
  if (edges && edges.length) {
    const items = edges.map((e) => nodeToItem(e.node, handle0)).filter(Boolean);
    if (items.length) {
      SS.log('instagram: ' + items.length + ' posts via embedded timeline JSON');
      const h = document.querySelector('header h2, header h1, header span[title]');
      return SS.success([SS.listing(SS.dedupe(items), { title: (h && SS.ws(h.textContent)) || (edges[0].node.user && edges[0].node.user.full_name) || handle0 })]);
    }
  }
}
// Next: Instagram's profile JSON (same-origin fetch, so the page's cookies apply; 401 unless signed in).
if (handle0 && !window.__ssIgApiTried) {
  window.__ssIgApiTried = true;
  try {
    const r = await fetch('https://www.instagram.com/api/v1/users/web_profile_info/?username=' + encodeURIComponent(handle0), { headers: { 'x-ig-app-id': '936619743392459', 'x-requested-with': 'XMLHttpRequest' }, credentials: 'include' });
    if (r.ok) {
      const j = await r.json();
      const user = j && j.data && j.data.user;
      const edges = (user && user.edge_owner_to_timeline_media && user.edge_owner_to_timeline_media.edges) || [];
      const items = edges.map((e) => nodeToItem(e.node, handle0)).filter(Boolean);
      if (items.length) {
        SS.log('instagram: ' + items.length + ' posts via web_profile_info');
        return SS.success([SS.listing(items, { title: user.full_name || handle0 })]);
      }
    } else SS.log('instagram: web_profile_info ' + r.status);
  } catch (e) { SS.log('instagram: web_profile_info failed: ' + e); }
}
// Last resort: the rendered grid (alt text only).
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
