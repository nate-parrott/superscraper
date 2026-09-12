import Foundation

// MARK: - Rules

public enum Target: String, Codable, Sendable, CaseIterable {
    case article
    case storiesList = "stories_list"
    case commentsList = "comments_list"
    case subscribableSearchResultsPage = "subscribable_search_results_page"
}

public enum ExtractMode: String, Codable, Sendable {
    /// Fetch the HTML with URLSession, parse it with DOMParser inside a (blank) webview, run `staticExtractor`.
    case staticHTML = "static_html"
    /// Load the page live in a webview, poll `dynamicExtractor` until it settles.
    case webview
}

public enum CookiePolicy: String, Codable, Sendable {
    /// Use the shared persistent website data store (cookies survive; sign-in works).
    case persistent
    /// Use a throwaway non-persistent data store.
    case ephemeral
}

public struct SignInSpec: Codable, Sendable, Equatable {
    public var loginPageUrl: String
    /// false when the site returns listings without sign-in but only partial article bodies (e.g. paywalls).
    public var required: Bool
    /// JS (function body or expression) evaluated in a webview at `loginPageUrl`. Must produce
    /// `{state: 'unknown' | 'signed_in' | 'signed_out'}`.
    public var signInStateChecker: String
    public init(loginPageUrl: String, required: Bool, signInStateChecker: String) {
        self.loginPageUrl = loginPageUrl; self.required = required; self.signInStateChecker = signInStateChecker
    }
}

public struct RSSUrlScheme: Codable, Sendable, Equatable {
    /// Regex run against the input URL; capture groups are spliced into `urlTemplate` as $1, $2...
    /// Defaults to the rule's `urlRegex` when omitted.
    public var captureRegex: String?
    public var urlTemplate: String
    public var isFullText: Bool
    public init(captureRegex: String? = nil, urlTemplate: String, isFullText: Bool) {
        self.captureRegex = captureRegex; self.urlTemplate = urlTemplate; self.isFullText = isFullText
    }
}

/// Optional rewrite of the URL that is actually fetched (static_html) or loaded (webview) — e.g. a JSON API endpoint,
/// or a page that renders when the target page doesn't. Capture groups from `urlRegex` are spliced in as $1, $2...
/// Extractors always receive the original target URL as `url`; webview extractors also get `pageUrl` (location.href).
public struct FetchSpec: Codable, Sendable, Equatable {
    public var urlTemplate: String?
    public var headers: [String: String]?
    public init(urlTemplate: String? = nil, headers: [String: String]? = nil) {
        self.urlTemplate = urlTemplate; self.headers = headers
    }
}

public struct Rule: Codable, Sendable, Equatable {
    public var urlRegex: String
    public var target: Target
    public var signIn: SignInSpec?
    public var extractMode: ExtractMode?
    /// JS source of `({dom, url, html}) => StaticExtractOutput`. Function body or expression; may be async.
    public var staticExtractor: String?
    /// JS source of `({url}) => DynamicExtractOutput` run inside the live page.
    public var dynamicExtractor: String?
    public var rssUrlScheme: RSSUrlScheme?
    public var fetch: FetchSpec?
    public var cookiePolicy: CookiePolicy?
    /// Extra time (ms) to wait after page load before the first dynamic extraction attempt.
    public var initialDelayMs: Int?
    /// Overall timeout (ms) for webview rules. Default 25s.
    public var timeoutMs: Int?
    /// Optional human notes; ignored by the engine.
    public var notes: String?

    // Populated by the loader when `*File` keys are used in JSON on disk.
    public var staticExtractorFile: String?
    public var dynamicExtractorFile: String?

    public init(urlRegex: String, target: Target, signIn: SignInSpec? = nil, extractMode: ExtractMode? = nil,
                staticExtractor: String? = nil, dynamicExtractor: String? = nil, rssUrlScheme: RSSUrlScheme? = nil,
                fetch: FetchSpec? = nil, cookiePolicy: CookiePolicy? = nil, initialDelayMs: Int? = nil,
                timeoutMs: Int? = nil, notes: String? = nil) {
        self.urlRegex = urlRegex; self.target = target; self.signIn = signIn; self.extractMode = extractMode
        self.staticExtractor = staticExtractor; self.dynamicExtractor = dynamicExtractor
        self.rssUrlScheme = rssUrlScheme; self.fetch = fetch; self.cookiePolicy = cookiePolicy
        self.initialDelayMs = initialDelayMs; self.timeoutMs = timeoutMs; self.notes = notes
    }

    public var effectiveMode: ExtractMode {
        if let extractMode { return extractMode }
        if rssUrlScheme != nil { return .staticHTML }
        if dynamicExtractor != nil { return .webview }
        return .staticHTML
    }

    public func matches(_ url: URL) -> Bool {
        return Regex.firstMatch(urlRegex, in: url.absoluteString) != nil
    }
}

public struct ScraperConfig: Codable, Sendable, Equatable {
    public var rules: [Rule]
    public var notes: String?
    public init(rules: [Rule], notes: String? = nil) { self.rules = rules; self.notes = notes }
}

// MARK: - Items

public struct ImageModel: Codable, Sendable, Equatable {
    public struct Size: Codable, Sendable, Equatable {
        public var w: Double; public var h: Double
        public init(w: Double, h: Double) { self.w = w; self.h = h }
    }
    public enum EstSize: String, Codable, Sendable { case large, small }
    public var url: String
    public var size: Size?
    public var estSize: EstSize?
    public init(url: String, size: Size? = nil, estSize: EstSize? = nil) { self.url = url; self.size = size; self.estSize = estSize }
}

public struct ArticleContent: Codable, Sendable, Equatable {
    public var title: String
    public var markdown: String
    public var heroImage: String?
    public var author: String?
    public var publishedAt: String?
    public var excerpt: String?
    public init(title: String, markdown: String, heroImage: String? = nil, author: String? = nil, publishedAt: String? = nil, excerpt: String? = nil) {
        self.title = title; self.markdown = markdown; self.heroImage = heroImage; self.author = author; self.publishedAt = publishedAt; self.excerpt = excerpt
    }
}

public struct Embed: Codable, Sendable, Equatable {
    public var text: String
    public var url: String
    public var image: ImageModel?
    public var captionOrPoster: String?
    public init(text: String, url: String, image: ImageModel? = nil, captionOrPoster: String? = nil) {
        self.text = text; self.url = url; self.image = image; self.captionOrPoster = captionOrPoster
    }
}

public struct InFeedHtml: Codable, Sendable, Equatable {
    public var html: String
    public var fixedSize: ImageModel.Size?
    public var aspect: Double?
    public init(html: String, fixedSize: ImageModel.Size? = nil, aspect: Double? = nil) { self.html = html; self.fixedSize = fixedSize; self.aspect = aspect }
}

public struct ListingItem: Codable, Sendable, Equatable {
    public var id: String
    public var url: String
    public var mainText: String?
    public var secondaryText: String?
    public var commentsUrl: String?
    public var commentsCount: Int?
    public var upvotesCount: Int?
    public var embed: Embed?
    public var images: [ImageModel]
    public var fullArticleContent: ArticleContent?
    public var inFeedHtml: InFeedHtml?
    public var publishedAt: String?
    public var author: String?

    public init(id: String, url: String, mainText: String? = nil, secondaryText: String? = nil, commentsUrl: String? = nil,
                commentsCount: Int? = nil, upvotesCount: Int? = nil, embed: Embed? = nil, images: [ImageModel] = [],
                fullArticleContent: ArticleContent? = nil, inFeedHtml: InFeedHtml? = nil, publishedAt: String? = nil, author: String? = nil) {
        self.id = id; self.url = url; self.mainText = mainText; self.secondaryText = secondaryText; self.commentsUrl = commentsUrl
        self.commentsCount = commentsCount; self.upvotesCount = upvotesCount; self.embed = embed; self.images = images
        self.fullArticleContent = fullArticleContent; self.inFeedHtml = inFeedHtml; self.publishedAt = publishedAt; self.author = author
    }

    enum CodingKeys: String, CodingKey {
        case id, url, mainText, secondaryText, commentsUrl, commentsCount, upvotesCount, embed, images, fullArticleContent, inFeedHtml, publishedAt, author
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        mainText = try c.decodeIfPresent(String.self, forKey: .mainText)
        secondaryText = try c.decodeIfPresent(String.self, forKey: .secondaryText)
        commentsUrl = try c.decodeIfPresent(String.self, forKey: .commentsUrl)
        commentsCount = try c.decodeIfPresent(Int.self, forKey: .commentsCount)
        upvotesCount = try c.decodeIfPresent(Int.self, forKey: .upvotesCount)
        embed = try c.decodeIfPresent(Embed.self, forKey: .embed)
        images = try c.decodeIfPresent([ImageModel].self, forKey: .images) ?? []
        fullArticleContent = try c.decodeIfPresent(ArticleContent.self, forKey: .fullArticleContent)
        inFeedHtml = try c.decodeIfPresent(InFeedHtml.self, forKey: .inFeedHtml)
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        author = try c.decodeIfPresent(String.self, forKey: .author)
    }
}

public struct ArticleListing: Codable, Sendable, Equatable {
    public var items: [ListingItem]
    public var title: String?
    public init(items: [ListingItem], title: String? = nil) { self.items = items; self.title = title }
}

public struct Comment: Codable, Sendable, Equatable {
    public var id: String
    public var author: String?
    public var markdown: String
    public var url: String?
    public var parentId: String?
    public var depth: Int?
    public var upvotesCount: Int?
    public var publishedAt: String?
    public init(id: String, author: String? = nil, markdown: String, url: String? = nil, parentId: String? = nil, depth: Int? = nil, upvotesCount: Int? = nil, publishedAt: String? = nil) {
        self.id = id; self.author = author; self.markdown = markdown; self.url = url; self.parentId = parentId; self.depth = depth; self.upvotesCount = upvotesCount; self.publishedAt = publishedAt
    }
}

public struct Comments: Codable, Sendable, Equatable {
    public var comments: [Comment]
    public var title: String?
    public init(comments: [Comment], title: String? = nil) { self.comments = comments; self.title = title }
}

/// One extracted item. Extractors emit `{kind: 'article'|'listing'|'comments', ...fields}`.
public enum Item: Codable, Sendable, Equatable {
    case article(ArticleContent)
    case listing(ArticleListing)
    case comments(Comments)

    enum CodingKeys: String, CodingKey { case kind }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "article": self = .article(try ArticleContent(from: decoder))
        case "listing": self = .listing(try ArticleListing(from: decoder))
        case "comments": self = .comments(try Comments(from: decoder))
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown item kind \(kind)")
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .article(let a): try c.encode("article", forKey: .kind); try a.encode(to: encoder)
        case .listing(let l): try c.encode("listing", forKey: .kind); try l.encode(to: encoder)
        case .comments(let m): try c.encode("comments", forKey: .kind); try m.encode(to: encoder)
        }
    }
}

// MARK: - Extractor outputs

public enum ExtractState: String, Codable, Sendable {
    case needsSignIn = "needs_sign_in"
    case loadingOrUnknown = "loading_or_unknown"
    case failure
    case success
    /// Hand off to another URL (e.g. a handle page resolved to a canonical ID URL). Rules are matched again for `url`.
    case follow
}

/// Raw output of an extractor (static or dynamic).
public struct ExtractOutput: Codable, Sendable {
    public var state: ExtractState
    public var items: [Item]?
    public var error: String?
    public var debug: String?
    public var url: String?
}

// MARK: - Engine results

public struct ScrapeResult: Sendable {
    public enum Outcome: Sendable {
        case success([Item])
        case needsSignIn(SignInSpec)
        case noMatchingRule
        case failure(String)
        /// Internal: extractor asked to continue at another URL.
        case follow(URL)
    }
    public var outcome: Outcome
    public var rule: Rule?
    public var ruleSource: String?
    public var fetchedUrl: URL?
    public var durationMs: Int
    public var logs: [String]

    public init(outcome: Outcome, rule: Rule? = nil, ruleSource: String? = nil, fetchedUrl: URL? = nil, durationMs: Int = 0, logs: [String] = []) {
        self.outcome = outcome; self.rule = rule; self.ruleSource = ruleSource; self.fetchedUrl = fetchedUrl; self.durationMs = durationMs; self.logs = logs
    }

    public var items: [Item] {
        if case .success(let items) = outcome { return items }
        return []
    }
    public var isSuccess: Bool { if case .success = outcome { return true } else { return false } }
}

public enum SuperscraperError: Error, CustomStringConvertible {
    case timeout(String)
    case http(Int, URL)
    case network(String)
    case invalidRule(String)
    case js(String)
    case cancelled

    public var description: String {
        switch self {
        case .timeout(let s): return "timeout: \(s)"
        case .http(let code, let url): return "http \(code): \(url)"
        case .network(let s): return "network: \(s)"
        case .invalidRule(let s): return "invalid rule: \(s)"
        case .js(let s): return "js: \(s)"
        case .cancelled: return "cancelled"
        }
    }
}

// MARK: - Regex helpers

enum Regex {
    static func firstMatch(_ pattern: String, in string: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = string as NSString
        guard let m = re.firstMatch(in: string, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var groups: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return groups
    }

    /// Replace $0..$9 in template with capture groups.
    static func splice(template: String, groups: [String]) -> String {
        var out = template
        for (i, g) in groups.enumerated().reversed() {
            out = out.replacingOccurrences(of: "$\(i)", with: g)
        }
        return out
    }
}
