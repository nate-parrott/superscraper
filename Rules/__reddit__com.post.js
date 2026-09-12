async function redditThreadJSON(targetUrl) {
  const m = targetUrl.match(/reddit\.com(\/r\/[\w.-]+\/comments\/\w+)/);
  if (!m) throw new Error('not a thread url');
  const r = await fetch(m[1] + '.json?limit=200&raw_json=1&sort=confidence', { credentials: 'include', headers: { Accept: 'application/json' } });
  if (r.status === 403 || r.status === 401) return { blocked: true, status: r.status };
  if (!r.ok) throw new Error('reddit json http ' + r.status);
  return { data: await r.json() };
}
function redditMarkdown(d) {
  if (d.body_html) return SS.toMarkdown(d.body_html, { baseUrl: 'https://www.reddit.com' });
  if (d.selftext_html) return SS.toMarkdown(d.selftext_html, { baseUrl: 'https://www.reddit.com' });
  return d.body || d.selftext || '';
}
function redditImages(d) {
  const out = [];
  const push = (u, w, h) => { if (!u) return; u = u.replace(/&amp;/g, '&'); if (out.some((x) => x.url === u)) return; out.push({ url: u, size: w && h ? { w, h } : undefined, estSize: 'large' }); };
  if (d.media_metadata) for (const k of Object.keys(d.media_metadata)) { const mm = d.media_metadata[k]; if (mm && mm.s) push(mm.s.u || mm.s.gif, mm.s.x, mm.s.y); }
  if (d.preview && d.preview.images) for (const im of d.preview.images) { const s = im.source || {}; push(s.url, s.width, s.height); }
  if (/\.(jpe?g|png|gif|webp)(\?|$)/i.test(d.url || '')) push(d.url);
  return out;
}

let res;
try { res = await redditThreadJSON(url); } catch (e) { return SS.failure(String(e && e.message || e)); }
if (res.blocked) return SS.needsSignIn();
const post = res.data[0] && res.data[0].data && res.data[0].data.children[0] && res.data[0].data.children[0].data;
if (!post) return SS.failure('no post in json');
const images = redditImages(post);
let md = redditMarkdown(post);
if (post.url && !post.is_self && !/reddit\.com|redd\.it/.test(post.url) && !md.includes(post.url)) md = `[${post.url}](${post.url})\n\n` + md;
if (post.is_video && post.media && post.media.reddit_video) md += `\n\n[Video](${post.media.reddit_video.fallback_url})`;
for (const im of images.slice(1)) md += `\n\n![](${im.url})`;
if (!md.trim() && !images.length) return SS.failure('post has no body');
return SS.success([SS.article({ title: post.title, markdown: md, heroImage: images[0] ? images[0].url : undefined, author: post.author, publishedAt: post.created_utc ? new Date(post.created_utc * 1000).toISOString() : undefined })]);
