const body = dom.querySelector('#mw-content-text .mw-parser-output');
if (!body) return SS.failure('no parser output');
const clean = SS.clean(body, ['table.infobox', '.infobox', '.navbox', '.vertical-navbox', '.sidebar', '.metadata', '.ambox', '.hatnote', '.mw-editsection', '.reference', '.reflist', 'ol.references', '.mw-references-wrap', '#toc', '.toc', '.noprint', '.mw-empty-elt', 'sup.reference', '.shortdescription', '.printfooter', '.catlinks', '.mw-authority-control', '.portal-bar', '.side-box', 'style', '.mw-jump-link', '.thumb .magnify', 'span.mw-cite-backlink', '.navigation-not-searchable', '#External_links', '.error']);
// Drop trailing "References/External links/See also/Notes" sections.
for (const h of Array.from(clean.querySelectorAll('h2'))) {
  const t = SS.text(h).replace(/\[edit\]/g, '').trim();
  if (/^(References|External links|See also|Notes|Further reading|Bibliography|Citations|Sources|Footnotes)$/i.test(t)) {
    let el = h.closest('.mw-heading') || h;
    const toRemove = [];
    for (let n = el; n; n = n.nextElementSibling) { toRemove.push(n); if (n !== el && (n.matches('h2, .mw-heading2') )) { toRemove.pop(); break; } }
    toRemove.forEach((x) => x.remove());
  }
}
const title = SS.text(dom.querySelector('#firstHeading')) || SS.cleanTitle(SS.text(dom.querySelector('title')), 'Wikipedia');
const meta = SS.docMeta(dom, url);
let hero = meta.heroImage;
if (!hero) { const img = clean.querySelector('.thumb img, figure img, img'); if (img) hero = SS.imgSrc(img, url); }
const md = SS.toMarkdown(clean, { baseUrl: url, dropHeroUrl: hero });
return SS.success([SS.article({ title, markdown: md, heroImage: hero, excerpt: meta.excerpt })]);
