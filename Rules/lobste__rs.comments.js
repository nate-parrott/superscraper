let data;
try { data = JSON.parse(html); } catch (e) { return SS.failure('not json'); }
const comments = (data.comments || []).map((c) => ({
  id: c.short_id,
  author: c.commenting_user ? (typeof c.commenting_user === 'string' ? c.commenting_user : c.commenting_user.username) : undefined,
  markdown: SS.toMarkdown(c.comment || '', { baseUrl: data.short_id_url }) || (c.comment_plain || ''),
  url: c.url || c.short_id_url,
  parentId: c.parent_comment || undefined,
  depth: c.depth || 0,
  upvotesCount: c.score,
  publishedAt: SS.isoDate(c.created_at),
}));
return SS.success([SS.comments(comments, { title: data.title })]);
