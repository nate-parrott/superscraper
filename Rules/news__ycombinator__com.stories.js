const rows = SS.qa(dom, 'tr.athing');
if (!rows.length) return SS.failure('no story rows');
const items = [];
for (const row of rows) {
  const link = SS.q(row, '.titleline > a') || SS.q(row, 'a.titlelink');
  if (!link) continue;
  const id = row.id;
  const href = SS.absUrl(link.getAttribute("href"), url);
  const sub = row.nextElementSibling ? SS.q(row.nextElementSibling, '.subtext') : null;
  const commentsUrl = 'https://news.ycombinator.com/item?id=' + id;
  const score = SS.parseCount(SS.qText(sub, '.score'));
  const commentLink = sub ? SS.qa(sub, 'a').find((a) => /comment|discuss/.test(a.textContent)) : null;
  const commentsCount = commentLink ? (SS.parseCount(commentLink.textContent) || 0) : undefined;
  const site = SS.qText(row, '.sitestr');
  const age = sub ? SS.q(sub, '.age') : null;
  const user = sub ? SS.qText(sub, '.hnuser') : '';
  const parts = [];
  if (site) parts.push(site);
  if (user) parts.push('by ' + user);
  if (age) parts.push(SS.text(age));
  items.push({
    id, url: href, mainText: SS.text(link), commentsUrl, commentsCount, upvotesCount: score,
    secondaryText: parts.join(' · ') || undefined, images: [],
    publishedAt: age ? SS.isoDate(age.getAttribute('title') ? age.getAttribute('title').split(' ')[0] : null) : undefined,
    author: user || undefined,
  });
}
if (!items.length) return SS.failure('no items parsed');
const more = SS.q(dom, 'a.morelink');
return SS.success([SS.listing(items, { title: SS.cleanTitle(SS.text(dom.querySelector('title')), 'Hacker News') || 'Hacker News', nextPageUrl: more ? SS.absUrl(more.getAttribute('href'), url) : undefined })]);
