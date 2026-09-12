let data;
try { data = JSON.parse(html); } catch (e) { return SS.failure('not json: ' + html.slice(0, 80)); }
const stories = Array.isArray(data) ? data : (data.stories || data.items || []);
if (!stories.length) return SS.failure('no stories');
const items = stories.map((s) => ({
  id: s.short_id || s.short_id_url,
  url: s.url || s.short_id_url,
  mainText: s.title,
  commentsUrl: s.comments_url || s.short_id_url,
  commentsCount: s.comment_count,
  upvotesCount: s.score,
  secondaryText: [(s.tags || []).join(', '), s.submitter_user ? 'via ' + (typeof s.submitter_user === 'string' ? s.submitter_user : s.submitter_user.username) : ''].filter(Boolean).join(' · ') || undefined,
  publishedAt: SS.isoDate(s.created_at),
  images: [],
  fullArticleContent: s.description && s.description.length > 20 ? { title: s.title, markdown: SS.toMarkdown(s.description, { baseUrl: s.short_id_url }) } : undefined,
}));
return SS.success([SS.listing(items, { title: 'Lobsters' })]);
