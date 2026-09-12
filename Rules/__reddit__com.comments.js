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

if (!document.querySelector('shreddit-app, shreddit-post, #AppRouter-main-content, body')) return SS.loading();
let res;
try { res = await redditThreadJSON(url); } catch (e) { return SS.failure(String(e && e.message || e)); }
if (res.blocked) return SS.needsSignIn();
const data = res.data;
const post = data[0] && data[0].data && data[0].data.children[0] && data[0].data.children[0].data;
const out = [];
const walk = (children, depth, parentId) => {
  for (const c of children || []) {
    if (c.kind !== 't1') continue;
    const d = c.data;
    out.push({ id: d.name, author: d.author, markdown: redditMarkdown(d), url: 'https://www.reddit.com' + (d.permalink || ''), parentId, depth, upvotesCount: d.score, publishedAt: d.created_utc ? new Date(d.created_utc * 1000).toISOString() : undefined });
    if (d.replies && d.replies.data) walk(d.replies.data.children, depth + 1, d.name);
  }
};
walk(data[1] && data[1].data ? data[1].data.children : [], 0, post ? post.name : undefined);
return SS.success([SS.comments(out, { title: post ? post.title : undefined })]);
