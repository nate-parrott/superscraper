Super scraper

I have this iOS app, feeeed. It allows people to subscribe to updates on websites and read articles in a neat reader view. It can fall back to showing websites in web cards in the feed, and showing links as normal web views. But the ideal experience is that we parse stories off the webpage, turn them into feed items and use a parser to extract the stories on demand as markdown. 

I’d like to build a “scraping engine” that allows me to take a url and extract either a full article (markdown, plus some metadata) a list of stories, a list of comments, or nothing. We will call the thing we are extracting the ‘target’.

This scraping engine will run on an ios device, in the foreground. It will have various options for how to fetch and parse the content, depending on the restrictions imposed by the website. For example:
- a simple website that offers a full-text RSS feed is the best case. We can simply fetch the feed and emit the items with ful markdown content. We may want to strip suffixes or prefixes (‘[name] — NYTimes’ eg)
- for a simple website without a feed, we may need to fetch the html and then run a simple HTML-based extraction on it, without using a website. We can use Fuzi for this. We may be able to extract articles in a similar way.
- for instagram pages, we may need to perform js-based extraction within a webview, after waiting for XHR-driven content to expire. we may want to do this in a cookie-anonymous context, or in a cookies-preserved context, depending on the site’s behavior.
- for twitter pages, we may need to perform js-based extraction after the user signs in! In this case, our scrape description should proscribe a way to check if a user is signed in (e.g. an extraction failing in a certain way) and the url to visit to sign them in, and a condition in the webview that would tell us when sign-in is complete (e.g. a js string we can run on a poll within the webview)

here’s how the system will work:
- we will build the “superscraper engine”, a Swift package that can run on mac or iOS, and a CLI for it (for you!). Choose the best user agent for this (maybe desktop or mobile safari?). Keep it consistent across devices. We will run using a pool of webviews; these webviews may run ‘live’, with or without cookies, but should be headless (muted, no permission dialogs, no alerts, etc). When handling using the html-only path, you should still use the webview to parse and traverse pages using domparser; just dont load the page natively. On-device, the pool generally needs only 1 webview. Strict timeouts to avoid bunch-ups.
- we will build a “superscraper repository” in this repo, which contains superscraper rules as JSON. We will deliver these rules in a superscraper configuration bundle, a zip artifact containing all the rules. Clients will store these on disk, loading only relevant rules. In the repo and when extracted/cached by the engine on-device, they will be stored in a domain-based scheme: nytimes__com.json or __tumblr__com.json (leading __ == wildcard subdomain). In addition, we will have a special scraper config for arbitrary articles that uses heuristics, like Readability: anyarticle.json. We will not build similar heuristics for extracting other targets, like comments or stories.
- you will do research and pull a wide set of popular websites; you will use the CLI to probe the structure of articles and homepages, and write rules.
- you will also build the anyarticle.json extractor system. this will only operate on plain html (no webview); you should use the CLI to cache a bunch of samples, with ground-truth MD content, and run evals to make sure you’ve gotten the content. it is slightly better to grab too much content than too little. We will use this extractor for sites that are not covered by extractors you’ve built yourself; it should have good coverage of known sites but needs to generalize well. Do not put per-site carve-outs in it; you can use a per-site scraper config for that.

Here’s what a config might look like:
{
  rules: Rule[]
  searchUrlScheme?: SearchScheme // search_scheme allows us to define ‘searchers’ that return subscribable items on a given site, e.g. searching subreddits or IG accounts. A client may choose to render a UI to allow users to type a search result; the rule is used to extract the items, which then is used to allow subscription
}

interface Rule {
  urlRegex: string
  target: ‘article’ | ‘stories_list’ | ‘comments_list’ | ’subscribable_search_results_page’
  signIn?: {loginPageUrl: ‘https://twitter.com’, required: bool /* can be false if returns full listings but partial artitcle content eg nyt*/, signInStateChecker: {js string that runs in the webview of loginPageUrl and returns any of these strings: {state: ‘unknown’ | ‘signed_in’ | ‘signed_out’}}
  extractMode: ‘static_html’ | ‘webview’
  staticExtractor: string // js of signature ({dom: DomParserInstance, url: url}) => StaticExtractOutput
  dynamicExtractor: srtring ( ({}) => DynamicExtractOutput
  rssUrlScheme?: {captureRegex?: string, urlTemplate: string, isFullText: bool} // alt way to write a rule to turn the input url into an rss url (splicing in capture groups optionally) if site provides rss. Do not use reddit's rss; it's heavily rate limited.
}

type DynamicExtractOutput  = {state: ‘needs_sign_in’ } | {state: ‘loading_or_unknown’} | {state: ‘failure’} | {state: ‘success’, items: Item[]}
type StatucExtractOutput  = {state: ‘needs_sign_in’ } | {state: ‘failure’} | {state: ‘success’, items: Item[]}

type Item = ArticleContent | ArticleListing | Comments | SearchResult

interface ArticleContent {
  title: string
  markdown: string
  heroImage?: string // shou;d not also be present near top of markdown
}

interface ArticleListing {
  items: {
    id: string // unique id per page; can be url
    url: string
    mainText: string? // eg title or tweet
    commentsUrl?: string
    commentsCount?: number
    upvotesCount?: number
    secondaryText?: string;
    embed?: {text: string, url: string, image: ImageModel?, captionOrPoster?: string} // eg for quote tweets or embed links
    images: ImageModel[] // can be shown as carousel
    fullArticleContent?: ArticleContent
    inFeedHtml?: { html: string, fixedSize?: {w, h}, aspect?: number}}  // runs in webview; can use aspect to size at native size, or fixedSize to scale content to fit; used for things like video embeds. use sparingly.
  }[]
}

interface ImageModel =
    {url: string, size?: {w, h}, estSize?: large | small}}

interface SearchScheme {
 cta: string // e.g. ‘Search subreddits’
 result_type_name: string // e.g. Subreddit, Account
 query_url_scheme: string // e.g. https://instagram.com/search?q=$Q$ // make sure you define a target: subscribable_search_results_page that matches this so you can extract the results
}

IMPORTANT: ignore the searchUrlScheme + SearchShcme  + SearchResult + subscribable_search_results_page stuff for now. keeping for future!

Repo: Create a new repo for this using the tangerine MCP. Call it superscraper. Can be public to start. When we commit, the engine will use the public repo’s static Releases to fetch content. Might be nice to have a script to upload new releases. engine should fetch (with etag’ing) daily.

Maintain a README.md file for external readers, and a CLAUDE.md file describing the workings of the system.

Also provide a simple mac app to serve as a testbed; allow users to paste in urls, optionally handle auth flow; show feeds and extracted articles. Keep it super simple. Have a button called 'report problem' that writes details into the repo's path (/Users/nparrott/Documents/SW/superscraper/errors; maybe we pick a report url path on first report.) so agent can debug later.
