const head = html.slice(0, 2000);
const looksLikeFeed = /^\s*(?:<\?xml[^>]*>)?\s*(?:<!--[\s\S]*?-->\s*)*<(?:rss|feed|rdf:RDF)\b/i.test(head) || (/^\s*\{/.test(head) && /"version"\s*:\s*"https?:\/\/jsonfeed\.org/.test(head));
if (looksLikeFeed) {
  const feed = SS.parseFeed(html, url);
  if (!feed.items.length) return SS.failure('feed has no items');
  const full = feed.items.filter((i) => i.contentHtml && i.contentHtml.length > 300).length > feed.items.length / 2;
  return SS.success([SS.feedToListing(feed, { isFullText: full, siteNames: [SS.host(url)] })]);
}
// HTML page: autodiscover a feed link.
const links = SS.qa(dom, 'link[rel="alternate"]').filter((l) => /rss|atom|feed\+json|json/i.test(l.getAttribute('type') || ''));
const pick = links.find((l) => /rss|atom/i.test(l.getAttribute('type'))) || links[0];
if (pick) {
  const feedUrl = SS.absUrl(pick.getAttribute('href'), url);
  if (feedUrl && !/comments/i.test(feedUrl)) return SS.follow(feedUrl);
}
// Common conventions as a last resort.
const a = SS.qa(dom, 'a[href]').find((x) => /\/(feed|rss|atom)(\.xml|\.rss|\.atom)?\/?$/i.test(x.getAttribute('href') || '') || /^(rss|feed|subscribe via rss)$/i.test(SS.text(x)));
if (a) return SS.follow(SS.absUrl(a.getAttribute('href'), url));
return SS.failure('no feed found on page');
