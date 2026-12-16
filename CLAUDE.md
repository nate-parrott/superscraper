# Superscraper — how it works (for agents and maintainers)

## Layout

- `Package.swift` — SwiftPM. Products: `SuperscraperEngine` (library, iOS 16+/macOS 13+), `superscraper` (CLI, macOS), `SuperscraperTestbed` (mac app, `swift run SuperscraperTestbed`).
- `Sources/SuperscraperEngine/`
  - `Models.swift` — `Rule`, `ScraperConfig`, item types (`ArticleContent`, `ArticleListing`/`ListingItem`, `Comments`/`Comment`, `ImageModel`, `Embed`, `InFeedHtml`), `ExtractOutput`, `ScrapeResult`.
  - `RuleStore.swift` — loads rule JSON from a directory using the domain naming scheme; resolves `*File` references; appends the `anyarticle.json` / `anyfeed.json` fallbacks.
  - `WebViewPool.swift` — `HeadlessWebView` (WKWebView: muted, media playback refused + media resources blocked, no dialogs/permissions/popups, non-http schemes blocked, our runtime injected into a private `WKContentWorld`) and `WebViewPool`: a background page-loading lane (`lease(policy:priority:)`, persistent vs ephemeral cookie stores, bounded by `poolSize`, resizable at runtime via `pool.maxSize`), a reserved page-loading view for `.userInitiated` work (never used by background leases; a temporary overflow view is created if it's busy), and a reusable blank-view lane for static extraction (`leaseStatic`), so parsing fetched HTML never waits behind a live page load. Background waiters are served by `FetchPriority`. The user agent constant lives here.
  - `Fetcher.swift` — URLSession fetch with the same UA, shared cookie jar, charset sniffing. `FetchPriority` and the `SuperscraperTransport` protocol live here: a host can set `EngineOptions.transport` to route every fetch (and the bundle download) through its own request queue.
  - `Engine.swift` — `SuperscraperEngine.scrape(url:target:)`: picks matching rules (site rules first, fallbacks last), runs them in order until one succeeds, handles `needs_sign_in` and `follow`. Also `checkSignInState`, `runStaticJS`/`runLiveJS` for the CLI.
  - `BundleUpdater.swift` — daily ETag-checked download of the rules zip from GitHub Releases, atomic extract into `<cache>/rules`.
  - `Resources/runtime.js` — the `SS` helper library injected into every extraction context. Ships with the engine (not the bundle), so keep it backward compatible.
- `Sources/superscraper-cli/main.swift` — CLI (`scrape`, `rules`, `fetch`, `probe`, `js`, `sample`, `eval`, `bundle`, `sign-in`).
- `Sources/SuperscraperTestbed/main.swift` — the mac testbed. "Report problem" writes JSON into `errors/`.
- `Rules/` — the rules repository (see below). `Evals/samples/` — cached pages + expected markdown for `anyarticle` (many `expected.md` are drafts of our own output; treat as regression tests, not ground truth). `Evals/holdout/` — **hidden holdout set**: pages from sites with no rules, graded independently by an LLM (see its README). Never look at per-sample diffs there while tuning `anyarticle.js`; only run `superscraper eval --dir Evals/holdout` for the aggregate.
- `Scripts/release.sh` — build + publish the bundle. `Scripts/probe-site.sh <url>` — one-shot look at a site.
- `errors/` — problem reports from the testbed (url, target, rule, outcome, logs, items, user note). Check here when asked to debug ("the feedback bin"). Note the testbed bundles its own copy of `runtime.js`; after runtime changes rebuild it (`swift run SuperscraperTestbed`) or rules that use new `SS` helpers will throw.

## Rule files

File name = host with `.` → `__`; a leading `__` means "any subdomain" (`__tumblr__com.json` matches `staff.tumblr.com`). Lookup order for `www.foo.bar.com`: `www__foo__bar__com.json`, `foo__bar__com.json` (www stripped), `__www__foo__bar__com.json`, `__foo__bar__com.json`, `__bar__com.json`. All matching files contribute rules (most specific first, file order within a file). `anyarticle.json` is appended for `article`, `anyfeed.json` for `stories_list`.

```
Rule {
  urlRegex            case-insensitive; capture groups are spliced into templates as $1, $2 …
  target              article | stories_list | comments_list   (subscribable_search_results_page reserved)
  extractMode         static_html (default) | webview
  rssUrlScheme        {captureRegex?, urlTemplate, isFullText}  → fetch a feed and emit a listing (takes precedence)
  fetch               {urlTemplate?, headers?}  static: URL actually fetched (JSON APIs, alternate hosts); webview: page loaded instead of the target
  staticExtractor / staticExtractorFile      JS, see below
  dynamicExtractor / dynamicExtractorFile    JS, see below
  signIn              {loginPageUrl, required, signInStateChecker (JS or "@file:x.js") → {state: signed_in|signed_out|unknown}}
  cookiePolicy        persistent (default; shared WKWebsiteDataStore, where the app's sign-in cookies live) | ephemeral
  initialDelayMs, timeoutMs (webview), notes
}
```

Engine flow per rule: `rssUrlScheme` → fetch feed → `SS.parseFeed` + `SS.feedToListing`. `static_html` → `Fetcher` → blank webview → `SS.parseHTML(html, url)` → extractor. `webview` → load page (persistent/ephemeral store) → wait `initialDelayMs` → evaluate the extractor every ~0.7s until it returns something other than `loading_or_unknown` or `timeoutMs` elapses. Results: `success` (items) · `failure` (next rule is tried; `anyarticle`/`anyfeed` are last) · `needs_sign_in` (returned to the caller with the rule's `signIn` spec) · `follow` (re-run matching at another URL, max 2 hops).

## Extractor contract

Extractor source is compiled at runtime and may be: an async **function body** (uses `return`), a bare **expression**, or a **function expression**. Helper `function` declarations before the body are fine.

- static: `{dom, url, html}` — `dom` is a `DOMParser` document with `<base href=url>`; `html` is the raw text (parse JSON from it for APIs). No network access expected (fetch from `about:blank` is CORS-limited).
- dynamic: `{url, pageUrl}` in the live page (`document` is the page). `url` is the target the user asked for; `pageUrl` is `location.href` (differs when `fetch.urlTemplate` is set — e.g. Reddit loads the subreddit page and fetches the thread JSON from inside it). Return `SS.loading()` while content is still hydrating; you may scroll/`await SS.sleep()`; keep state on `window.__ss*` between polls.
- Return `SS.success([item, …])`, `SS.failure('why')`, `SS.needsSignIn()`, `SS.follow(url)`, `SS.loading()` (dynamic only).
- Items: `SS.article({title, markdown, heroImage?, author?, publishedAt?, excerpt?})`, `SS.listing(items, {title?})`, `SS.comments(comments, {title?})`. Listing items: `{id, url, mainText?, secondaryText?, commentsUrl?, commentsCount?, upvotesCount?, embed?, images: [{url, size?, estSize?}], fullArticleContent?, inFeedHtml?, publishedAt?, author?}`. Comments: `{id, author?, markdown, url?, parentId?, depth?, upvotesCount?, publishedAt?}`.
- **Ids must be stable across re-scrapes** — clients key read/seen state on them. Use the site's own identifier (feed `guid`/`id`, HN/Lobsters/Reddit/Bluesky/X post ids) or else the item's canonical URL; never derive an id from the title, position, or text, and never mint one (`Date.now()`, random). `SS.feedToListing` and `SS.itemFromLink` already do this; comments follow the same rule.
- Hero images must not also appear at the top of the markdown — pass `dropHeroUrl` to `SS.toMarkdown` or use `SS.articleFromElement`.
- `SS.log(...)` lines come back in `ScrapeResult.logs` (shown by `scrape -v` / `js`).

`SS` highlights: `toMarkdown(nodeOrHtml, {baseUrl, dropHeroUrl, skipSelector, keepImages, keepLinks})`, `parseFeed(text, baseUrl)` (RSS 2.0/Atom/RDF/JSON Feed), `feedToListing(feed, {isFullText, siteNames})`, `docMeta(dom, url)` (title/hero/author/date/description from OpenGraph + JSON-LD), `jsonLd`, `meta`, `imgSrc`/`imgModel` (srcset + lazy attrs), `clean(el, selectors)`, `cleanTitle`, `parseCount('1.2k')`, `isoDate`, `absUrl`, `dedupe`, `q/qa/text/ws`.

## anyarticle.json

`Rules/anyarticle.js` is a Readability-style scorer: strip obvious chrome → score `p/pre/td/text-div` elements (commas + length, class/role weights, link density) → pick the top container → climb through zero-text wrappers and gather sibling chunks (Condé Nast-style split bodies) → clean (unlikely classes, link-dense lists, byline blocks, duplicate title) → trim leading/trailing junk over "atomic blocks" (tag rows, "More from…", share bars, dates) → Markdown with the hero dropped → fall back to the cleaned body, then JSON-LD `articleBody`, else `failure`. Bias: keep slightly too much rather than too little. **No per-site carve-outs** — write a site rule instead. Score it with `superscraper eval` (`--write` saves `actual.md` next to each sample; `--diff` shows missing/extra words; `--dir Evals/holdout` for the honest number; `--extractor mercury --mercury-js <path to Reeeed's mercury.web.js>` runs Postlight Mercury through the same scorer for comparison). Mozilla Readability's `test/test-pages` can be converted into an eval dir (source.html → page.html, expected.html → text) for a large independent set — anyarticle scores ~0.94 F1 there. Add samples with `superscraper sample <url> --name <n>` and correct `expected.md` by hand (`--no-draft` skips the draft; `--text` also writes `page.txt`, the visible text, for LLM graders).

## Workflow for a new site

1. `.build/debug/superscraper probe <url>` (static) or `probe --live` (rendered) — shows meta, advertised feeds, and a collapsed DOM outline with text/link/image counts.
2. Prefer a feed (`rssUrlScheme`) → then a JSON API or static HTML → webview only when needed (Reddit, X, Instagram, paywalls). Reddit RSS is off-limits (rate limited).
3. Iterate with `superscraper js <url> @Rules/file.js` (static) or `js --live` (dynamic); logs from `SS.log` print to stderr.
4. `superscraper scrape <url> -t <target> -v`, then `superscraper rules` to validate everything.
5. Sign-in rules: `signInStateChecker` runs on `loginPageUrl` in the shared data store; the testbed/app shows that page in a visible webview and polls the checker. To test signed-in rules from the CLI: `superscraper sign-in https://x.com --interactive` opens a window on the CLI's persistent cookie store (WebKit's default store for the `superscraper` process — separate from the testbed app's), polls the checker and exits once signed in; `--reset` wipes that store. Then `scrape` uses those cookies.

## Misc

- User agent: desktop Safari (`superscraperUserAgent`), identical for fetches and webviews on every platform.
- Timeouts: fetch 20s, static extract 10s, webview 25s default (`timeoutMs` per rule), poll every 0.7s.
- `engine.scrape(url:target:priority:)` — pass `.userInitiated` for something the user is waiting on (jumps the webview queue), `.background` for prefetch/feed refresh.
- Bundle: `superscraper bundle` zips `Rules/` (JSON + JS). Clients extract to `<cache>/rules` and load only the files for the host they need. `BundleUpdater` checks at most once a day with `If-None-Match`.
- Search schemes / `subscribable_search_results_page` are intentionally unimplemented (reserved in `Target`).
