// Shared helpers for Bluesky rules (inlined into each extractor by the rule files that need them).
function bskyPostUrl(post) {
  const rkey = post.uri.split('/').pop();
  return `https://bsky.app/profile/${post.author.handle}/post/${rkey}`;
}
function bskyText(post) {
  const rec = post.record || {};
  let text = rec.text || '';
  // Expand facet links so URLs aren't truncated.
  if (rec.facets && rec.facets.length) {
    try {
      const bytes = new TextEncoder().encode(text);
      const dec = new TextDecoder();
      let out = ''; let last = 0;
      const facets = rec.facets.slice().sort((a, b) => a.index.byteStart - b.index.byteStart);
      for (const f of facets) {
        const link = (f.features || []).find((x) => x.$type === 'app.bsky.richtext.facet#link');
        if (!link) continue;
        out += dec.decode(bytes.slice(last, f.index.byteStart));
        out += link.uri;
        last = f.index.byteEnd;
      }
      out += dec.decode(bytes.slice(last));
      text = out;
    } catch (e) { /* keep raw */ }
  }
  return text;
}
function bskyEmbed(post, item) {
  const e = post.embed; if (!e) return;
  const t = e.$type || '';
  const media = (m) => {
    const mt = m.$type || '';
    if (mt.startsWith('app.bsky.embed.images')) for (const im of m.images || []) { const img = { url: im.fullsize || im.thumb }; if (im.aspectRatio) img.size = { w: im.aspectRatio.width, h: im.aspectRatio.height }; img.estSize = 'large'; item.images.push(img); }
    else if (mt.startsWith('app.bsky.embed.video')) { if (m.thumbnail) item.images.push({ url: m.thumbnail, estSize: 'large', size: m.aspectRatio ? { w: m.aspectRatio.width, h: m.aspectRatio.height } : undefined }); if (m.playlist && !item.embed) item.embed = { text: 'Video', url: m.playlist, captionOrPoster: m.thumbnail }; }
    else if (mt.startsWith('app.bsky.embed.external')) { const x = m.external || {}; item.embed = { text: x.title || x.uri || '', url: x.uri, image: x.thumb ? { url: x.thumb } : undefined, captionOrPoster: x.description || undefined }; }
  };
  if (t.startsWith('app.bsky.embed.recordWithMedia')) { media(e.media || {}); quote(e.record && e.record.record); }
  else if (t.startsWith('app.bsky.embed.record')) quote(e.record);
  else media(e);
  function quote(r) {
    if (!r || !r.uri || !r.author) return;
    const q = { uri: r.uri, author: r.author, record: r.value || {} };
    const qi = { images: [] };
    // Quoted post's own media.
    for (const em of r.embeds || []) media(em);
    item.embed = { text: `${r.author.displayName || r.author.handle}: ${bskyText(q)}`, url: bskyPostUrl(q), image: undefined };
  }
}
function bskyItem(post, extra) {
  const item = { id: post.uri, url: bskyPostUrl(post), mainText: bskyText(post), images: [], author: post.author.displayName || post.author.handle, publishedAt: post.record && post.record.createdAt, commentsCount: post.replyCount, upvotesCount: post.likeCount, commentsUrl: bskyPostUrl(post) };
  bskyEmbed(post, item);
  Object.assign(item, extra || {});
  return item;
}

let data; try { data = JSON.parse(html); } catch (e) { return SS.failure('not json: ' + html.slice(0, 100)); }
if (data.error) return SS.failure(data.error + ': ' + (data.message || ''));
const root = data.thread;
if (!root || !root.post) return SS.failure('no thread');
const out = [];
const walk = (node, depth, parentId) => {
  for (const r of node.replies || []) {
    if (!r.post) continue;
    const it = bskyItem(r.post);
    out.push({ id: r.post.uri, author: it.author, markdown: it.mainText + (it.images.length ? '\n\n' + it.images.map((i) => `![](${i.url})`).join('\n') : '') + (it.embed ? `\n\n> [${it.embed.text}](${it.embed.url})` : ''), url: it.url, parentId, depth, upvotesCount: r.post.likeCount, publishedAt: it.publishedAt });
    walk(r, depth + 1, r.post.uri);
  }
};
walk(root, 0, root.post.uri);
return SS.success([SS.comments(out, { title: bskyText(root.post).slice(0, 80) })]);
