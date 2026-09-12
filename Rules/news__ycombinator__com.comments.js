const rows = SS.qa(dom, 'tr.athing.comtr');
const title = SS.qText(dom, '.fatitem .titleline a') || SS.cleanTitle(SS.text(dom.querySelector('title')), 'Hacker News');
if (!rows.length) {
  if (SS.q(dom, '.fatitem')) return SS.success([SS.comments([], { title })]);
  return SS.failure('no comment rows');
}
const comments = [];
for (const row of rows) {
  const id = row.id;
  const indentEl = SS.q(row, '.ind img, .ind');
  const width = parseInt((SS.q(row, '.ind img') || {}).getAttribute ? SS.q(row, '.ind img').getAttribute('width') : (indentEl ? indentEl.getAttribute('indent') : 0), 10) || 0;
  const depth = SS.q(row, '.ind img') ? Math.round(width / 40) : parseInt(indentEl ? indentEl.getAttribute('indent') || '0' : '0', 10);
  const body = SS.q(row, '.commtext');
  const author = SS.qText(row, '.hnuser');
  const age = SS.q(row, '.age');
  const markdown = body ? SS.toMarkdown(SS.clean(body, ['.reply']), { baseUrl: url }) : (SS.q(row, '.comment') ? '*[' + SS.text(SS.q(row, '.comment')).slice(0, 40) + ']*' : '');
  comments.push({ id, author: author || undefined, markdown, url: 'https://news.ycombinator.com/item?id=' + id, depth, publishedAt: age && age.getAttribute('title') ? SS.isoDate(age.getAttribute('title').split(' ')[0]) : undefined });
}
// Reconstruct parentId from depth order.
const stack = [];
for (const c of comments) {
  while (stack.length && stack[stack.length - 1].depth >= c.depth) stack.pop();
  c.parentId = stack.length ? stack[stack.length - 1].id : undefined;
  stack.push(c);
}
return SS.success([SS.comments(comments, { title })]);
