# Superscraper

Superscraper turns web pages into feeds and readable articles. It is the scraping engine behind
[feeeed](https://feeeed.nateparrott.com): give it a URL and it extracts one of three **targets**:

| target          | what you get                                                                                |
| --------------- | ------------------------------------------------------------------------------------------- |
| `article`       | title, Markdown body, hero image, author, date                                              |
| `stories_list`  | a list of items (title, link, images, counts, optional full article content, embeds…)       |
| `comments_list` | a threaded list of comments                                                                 |

It is three things in one repo:

1. **`SuperscraperEngine`** — a Swift package (iOS 16+ / macOS 13+) that runs a small pool of headless
   `WKWebView`s and applies JSON **rules** to fetch and parse pages. Static pages are fetched with
   `URLSession` and parsed with `DOMParser` inside a blank webview; JS-heavy or login-gated sites are
   loaded live in a webview and polled. RSS/Atom/JSON feeds are used whenever a site has one.
2. **`Rules/`** — the rules repository: one JSON file per domain (`nytimes__com.json`,
   `__tumblr__com.json` for wildcard subdomains), plus `anyarticle.json`, a Readability-style
   heuristic extractor for any article page, and `anyfeed.json`, standard feed autodiscovery.
   Rules are shipped to clients as a zip bundle attached to a GitHub Release and refreshed daily.
3. **`superscraper`** — a CLI for scraping, probing page structure, running evals and building the bundle,
   and **`SuperscraperTestbed`** — a tiny macOS app to try URLs, sign in to sites, and file problem reports.

## Quick start

```bash
swift build
.build/debug/superscraper scrape https://news.ycombinator.com/            # stories_list
.build/debug/superscraper scrape https://www.theverge.com/ -t stories_list  # via the site's feed
.build/debug/superscraper scrape https://simonwillison.net/2026/Sep/12/openai-agents-rubygems/  # article
.build/debug/superscraper scrape https://bsky.app/profile/bsky.app --json
swift run SuperscraperTestbed                                              # the mac testbed app
```

Using the engine in an app:

```swift
import SuperscraperEngine

// Rules are downloaded from the latest GitHub release into `cacheDir` (ETag-checked, at most daily).
let engine = SuperscraperEngine(cacheDirectory: cacheDir, seedRulesDirectory: bundledRulesDir)
try await engine.refreshRules()

let result = await engine.scrape(url: url, target: .storiesList)
switch result.outcome {
case .success(let items): ...          // [Item] — .article / .listing / .comments
case .needsSignIn(let spec): ...       // show spec.loginPageUrl in a WKWebView on the default data store,
                                       // poll SuperscraperEngine.evaluateSignInChecker(spec, in: webView)
case .noMatchingRule, .failure: ...    // fall back to a web view
}
```

One webview is enough on device (`EngineOptions.poolSize`). All webviews are muted, block dialogs and
permission prompts, never open windows, and use one consistent desktop Safari user agent.

## Rules

A rule file:

```json
{
  "rules": [
    {
      "urlRegex": "^https?://(?:www\\.)?theverge\\.com/?$",
      "target": "stories_list",
      "rssUrlScheme": { "urlTemplate": "https://www.theverge.com/rss/index.xml", "isFullText": true }
    },
    {
      "urlRegex": "^https?://news\\.ycombinator\\.com/item\\?id=(\\d+)",
      "target": "comments_list",
      "extractMode": "static_html",
      "staticExtractorFile": "news__ycombinator__com.comments.js"
    },
    {
      "urlRegex": "^https?://(?:x|twitter)\\.com/([A-Za-z0-9_]+)/?$",
      "target": "stories_list",
      "extractMode": "webview",
      "signIn": { "loginPageUrl": "https://x.com/login", "required": true, "signInStateChecker": "@file:__x__com.signin.js" },
      "dynamicExtractorFile": "__x__com.timeline.js"
    }
  ]
}
```

Extractors are JavaScript. Static extractors get `{dom, url, html}` (a `DOMParser` document with a
`<base>` set, the target URL, and the raw response text — JSON APIs work too); dynamic extractors run
inside the live page with `{url, pageUrl}` and return `SS.loading()` until the page has settled. Both use
the `SS` runtime helpers (`SS.toMarkdown`, `SS.parseFeed`, `SS.docMeta`, `SS.imgSrc`, …) and return
`SS.success([...])`, `SS.failure(msg)`, `SS.needsSignIn()` or `SS.follow(url)`. Listing and comment `id`s
must be stable across scrapes (the site's own id, or the canonical URL — never the title or position) so
clients can track seen/read state. See `CLAUDE.md` for the full contract and `Rules/*.js` for examples.

Covered today (~160 sources): Hacker News, Lobsters, Reddit, Bluesky, X/Twitter (sign-in), Instagram,
YouTube, Mastodon, Lemmy, Pinterest, Apple Podcasts, Wikipedia, Substack, Medium, Tumblr, WordPress.com,
Blogger, Beehiiv, Buttondown, GitHub, dev.to, arXiv; NYTimes, Guardian, BBC, NPR, Bloomberg, FT, WSJ,
Washington Post, CNN, Fox, NBC, ABC, CBS, LA Times, The Hill, Al Jazeera, Sky, Telegraph, Independent,
Daily Mail, CBC, ABC Australia, DW, Le Monde, Spiegel, El País, Times of India, Google News, Yahoo News;
The Verge, Ars Technica, TechCrunch, Wired, Engadget, Mashable, Gizmodo, CNET, ZDNet, The Register,
Slashdot, MacRumors, 9to5Mac/Google, MacStories, Six Colors, Hackaday; The Atlantic, New Yorker, Vox,
Economist, Time, Fortune, Forbes, Newsweek, Slate, Vice, Intercept, ProPublica, The Onion; IGN, Kotaku,
GameSpot, Eurogamer, Polygon, Pitchfork, Rolling Stone, Variety, Hollywood Reporter, Deadline, A.V. Club,
Vulture, Eater, Bon Appétit, ESPN, Bleacher Report, Sky Sports; Scientific American, New Scientist,
Science, Nature-adjacent Phys.org, Space.com, Quanta, Smithsonian, Atlas Obscura, Aeon, LRB, and more —
plus any site with an article page (`anyarticle`) or a discoverable feed (`anyfeed`). Rule files with an
empty `rules` array document sources that were tried and currently can't be served (AP, Reuters, etc.).

## Evals

`Evals/samples/<name>/` holds cached article HTML with hand-checked `expected.md`. Run
`superscraper eval` to score the `anyarticle` extractor (word-level precision/recall; recall matters more —
it is better to grab a little too much than too little). `superscraper sample <url> --name x` adds a sample.

## Releasing rules

`Scripts/release.sh` validates the rules, zips `Rules/` and publishes it as the latest GitHub release
asset; clients fetch `releases/latest/download/superscraper-rules.zip` with `If-None-Match` once a day.
