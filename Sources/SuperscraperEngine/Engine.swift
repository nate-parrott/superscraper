import Foundation
import WebKit

public enum SignInState: String, Sendable, Codable { case unknown, signedIn = "signed_in", signedOut = "signed_out" }

public struct EngineOptions: Sendable {
    public var poolSize: Int = 1
    public var fetchTimeout: TimeInterval = 20
    public var staticExtractTimeout: TimeInterval = 10
    public var webviewTimeout: TimeInterval = 25
    public var pollInterval: TimeInterval = 0.7
    public var verbose: Bool = false
    /// Blank views for static extraction (separate from the page-loading pool).
    public var staticPoolSize: Int = 1
    /// Host HTTP transport for fetches and bundle downloads (nil → the engine's own URLSession).
    public var transport: (any SuperscraperTransport)? = nil
    public init() {}
}

/// The Superscraper engine. Create one per process; it owns a pool of headless webviews.
///
///     let engine = SuperscraperEngine(rulesDirectory: rulesDir)
///     let result = await engine.scrape(url: url, target: .article)
public final class SuperscraperEngine: @unchecked Sendable {
    public let rules: RuleStore
    public let fetcher: Fetcher
    public let options: EngineOptions
    public let updater: BundleUpdater?
    @MainActor public let pool: WebViewPool
    public static let runtimeJS: String = {
        let url = Bundle.module.url(forResource: "runtime", withExtension: "js")!
        return try! String(contentsOf: url, encoding: .utf8)
    }()

    /// Rules loaded straight from a directory (the repo's Rules/ folder, or an extracted bundle).
    @MainActor
    public init(rulesDirectory: URL, options: EngineOptions = EngineOptions()) {
        self.rules = RuleStore(directory: rulesDirectory)
        self.fetcher = Fetcher(timeout: options.fetchTimeout, transport: options.transport)
        self.options = options
        self.updater = nil
        self.pool = WebViewPool(maxSize: options.poolSize, maxStatic: options.staticPoolSize, runtimeJS: Self.runtimeJS)
    }

    /// Rules fetched from the released bundle into `cacheDirectory` (refreshed daily with ETags).
    /// `seedRulesDirectory` (e.g. a copy of Rules/ inside the app bundle) is used until the first download succeeds.
    @MainActor
    public init(cacheDirectory: URL, bundleURL: URL = BundleUpdater.defaultBundleURL, seedRulesDirectory: URL? = nil, options: EngineOptions = EngineOptions()) {
        let u = BundleUpdater(bundleURL: bundleURL, cacheDirectory: cacheDirectory)
        u.transport = options.transport
        self.updater = u
        self.rules = RuleStore(directory: u.hasRules ? u.rulesDirectory : (seedRulesDirectory ?? u.rulesDirectory))
        self.fetcher = Fetcher(timeout: options.fetchTimeout, transport: options.transport)
        self.options = options
        self.pool = WebViewPool(maxSize: options.poolSize, maxStatic: options.staticPoolSize, runtimeJS: Self.runtimeJS)
    }

    /// Check for a new rules bundle (no-op unless a day has passed, or `force`).
    @discardableResult
    public func refreshRules(force: Bool = false) async throws -> Bool {
        guard let updater else { return false }
        let updated = try await updater.updateIfNeeded(force: force)
        if updated || rules.directory != updater.rulesDirectory, updater.hasRules { rules.setDirectory(updater.rulesDirectory) }
        return updated
    }

    // MARK: - Resolution helpers for clients

    /// How the rules would serve a stories list for `url`, without fetching anything. Clients use this to prefer
    /// their native feed handling: `.feed(url)` means a site rule just points at an RSS/Atom feed.
    public enum ListingResolution: Sendable, Equatable {
        case feed(URL)          // a site rule maps this URL to a feed
        case siteRule(String)   // a site-specific static/webview rule (file name) handles it
        case fallbackOnly       // only the generic anyfeed fallback matches
    }
    public func resolveListing(for url: URL) -> ListingResolution {
        for loaded in rules.rules(for: url, target: .storiesList) where loaded.source != "anyfeed.json" {
            if let rss = loaded.rule.rssUrlScheme {
                let groups = Regex.firstMatch(rss.captureRegex ?? loaded.rule.urlRegex, in: url.absoluteString) ?? [url.absoluteString]
                if let feedURL = URL(string: Regex.splice(template: rss.urlTemplate, groups: groups)) { return .feed(feedURL) }
                continue
            }
            return .siteRule(loaded.source)
        }
        return .fallbackOnly
    }

    // MARK: - Scraping

    /// `priority`: user-initiated scrapes jump the webview queue (and get a temporary webview if the pool is busy);
    /// background ones wait their turn. It is also passed to the host transport.
    public func scrape(url: URL, target: Target? = nil, priority: FetchPriority = .normal) async -> ScrapeResult {
        await scrape(url: url, target: target, priority: priority, hops: 0)
    }

    func scrape(url: URL, target: Target?, priority: FetchPriority, hops: Int) async -> ScrapeResult {
        let start = Date()
        let candidates = rules.rules(for: url, target: target)
        if candidates.isEmpty {
            return ScrapeResult(outcome: .noMatchingRule, rule: nil, ruleSource: nil, fetchedUrl: url, durationMs: ms(since: start), logs: [])
        }
        var last: ScrapeResult?
        var logs: [String] = []
        for c in candidates {
            var r = await scrape(url: url, using: c, priority: priority)
            logs += r.logs
            r.logs = logs
            switch r.outcome {
            case .success, .needsSignIn: return r
            case .follow(let next):
                if hops >= 2 { logs.append("too many follow hops"); last = r; continue }
                logs.append("[\(c.source)] follow -> \(next)")
                var f = await scrape(url: next, target: target ?? c.rule.target, priority: priority, hops: hops + 1)
                f.logs = logs + f.logs
                return f
            case .failure(let why):
                logs.append("[\(c.source)] failed: \(why)")
                last = r
            case .noMatchingRule: last = r
            }
        }
        return last ?? ScrapeResult(outcome: .noMatchingRule, rule: nil, ruleSource: nil, fetchedUrl: url, durationMs: ms(since: start), logs: logs)
    }

    public func scrape(url: URL, using loaded: LoadedRule, priority: FetchPriority = .normal) async -> ScrapeResult {
        let start = Date()
        let rule = loaded.rule
        var logs: [String] = []
        func done(_ o: ScrapeResult.Outcome, fetched: URL? = nil) -> ScrapeResult {
            ScrapeResult(outcome: o, rule: rule, ruleSource: loaded.source, fetchedUrl: fetched ?? url, durationMs: ms(since: start), logs: logs)
        }
        do {
            let out: ExtractOutput
            var fetched = url
            if let rss = rule.rssUrlScheme {
                let groups = Regex.firstMatch(rss.captureRegex ?? rule.urlRegex, in: url.absoluteString) ?? [url.absoluteString]
                guard let feedURL = URL(string: Regex.splice(template: rss.urlTemplate, groups: groups)) else { throw SuperscraperError.invalidRule("bad rss url template") }
                fetched = feedURL
                logs.append("fetching feed \(feedURL)")
                let resp = try await fetcher.fetch(feedURL, headers: rule.fetch?.headers ?? [:], accept: "application/rss+xml, application/atom+xml, application/feed+json, application/xml;q=0.9, text/xml;q=0.9, */*;q=0.8", priority: priority)
                let siteNames = url.host.map { [$0.replacingOccurrences(of: "www.", with: "")] } ?? []
                let body = """
                const feed = SS.parseFeed(text, url);
                const listing = SS.feedToListing(feed, {isFullText: isFullText, siteNames: siteNames});
                return SS.success([listing]);
                """
                out = try await runStatic(body: body, extra: ["text": resp.text, "isFullText": rss.isFullText, "siteNames": siteNames], url: url, html: "", timeout: options.staticExtractTimeout, priority: priority)
            } else {
                switch rule.effectiveMode {
                case .staticHTML:
                    guard let src = rule.staticExtractor else { throw SuperscraperError.invalidRule("static_html rule without staticExtractor") }
                    if let t = rule.fetch?.urlTemplate {
                        let groups = Regex.firstMatch(rule.urlRegex, in: url.absoluteString) ?? [url.absoluteString]
                        guard let u = URL(string: Regex.splice(template: t, groups: groups)) else { throw SuperscraperError.invalidRule("bad fetch url template") }
                        fetched = u
                    }
                    logs.append("fetching \(fetched)")
                    let resp = try await fetcher.fetch(fetched, headers: rule.fetch?.headers ?? [:], priority: priority)
                    logs.append("fetched \(resp.data.count) bytes (\(resp.contentType ?? "?")) final=\(resp.finalURL) in \(ms(since: start))ms")
                    out = try await runStatic(body: Self.compileExtractorJS(argNames: "{dom, url, html}") + "\nlet __v = await __fn(__ctx); if (typeof __v === 'function') __v = await __v(__ctx); return __v;", extra: ["__src": src], url: url.absoluteString, html: resp.text, timeout: options.staticExtractTimeout, finalUrl: resp.finalURL.absoluteString, priority: priority)
                    logs.append("static extraction done in \(ms(since: start))ms total")
                case .webview:
                    guard let src = rule.dynamicExtractor else { throw SuperscraperError.invalidRule("webview rule without dynamicExtractor") }
                    if let t = rule.fetch?.urlTemplate {
                        let groups = Regex.firstMatch(rule.urlRegex, in: url.absoluteString) ?? [url.absoluteString]
                        guard let u = URL(string: Regex.splice(template: t, groups: groups)) else { throw SuperscraperError.invalidRule("bad fetch url template") }
                        fetched = u
                    }
                    out = try await runDynamic(url: url, pageUrl: fetched, rule: rule, src: src, priority: priority, logs: &logs)
                }
            }
            logs += out.debug.map { [$0] } ?? []
            switch out.state {
            case .success:
                let items = out.items ?? []
                if items.isEmpty { return done(.failure("extractor returned success with no items"), fetched: fetched) }
                return done(.success(items), fetched: fetched)
            case .needsSignIn:
                if let s = rule.signIn { return done(.needsSignIn(s), fetched: fetched) }
                return done(.failure("extractor reported needs_sign_in but rule has no signIn spec"), fetched: fetched)
            case .failure: return done(.failure(out.error ?? "extractor failure"), fetched: fetched)
            case .loadingOrUnknown: return done(.failure("still loading at timeout"), fetched: fetched)
            case .follow:
                guard let s = out.url, let u = URL(string: s) else { return done(.failure("follow without url"), fetched: fetched) }
                return done(.follow(u), fetched: fetched)
            }
        } catch {
            return done(.failure("\(error)"))
        }
    }

    // MARK: - Sign-in

    /// Load the sign-in page in a persistent-cookie headless webview and evaluate the rule's checker.
    public func checkSignInState(_ spec: SignInSpec) async -> SignInState {
        guard let url = URL(string: spec.loginPageUrl) else { return .unknown }
        let view = await pool.lease(policy: .persistent)
        defer { Task { @MainActor in self.pool.release(view) } }
        do {
            try await view.load(url, timeout: options.webviewTimeout)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return try await Self.evaluateSignInChecker(spec, in: view)
        } catch { return .unknown }
    }

    /// Evaluate a sign-in checker in any WKWebView (e.g. the visible one the host app uses for login).
    @MainActor
    public static func evaluateSignInChecker(_ spec: SignInSpec, in webView: WKWebView) async throws -> SignInState {
        let js = "(async () => { \(wrapExtractor(spec.signInStateChecker, argNames: "{url}")) })().then(r => JSON.stringify(r))"
        let v = try await webView.evaluateJavaScript(js)
        return decodeSignInState(v)
    }

    @MainActor
    static func evaluateSignInChecker(_ spec: SignInSpec, in view: HeadlessWebView) async throws -> SignInState {
        let body = "\(wrapExtractor(spec.signInStateChecker, argNames: "{url}"))\n"
        let js = "const url = location.href; const __r = await (async () => { \(body) })(); return JSON.stringify(__r);"
        let v = try await view.callAsync(js, timeout: 5)
        return decodeSignInState(v)
    }

    static func decodeSignInState(_ v: Any?) -> SignInState {
        guard let s = v as? String, let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let st = o["state"] as? String else { return .unknown }
        return SignInState(rawValue: st) ?? .unknown
    }

    // MARK: - Low-level helpers (also used by the CLI)

    /// Run a static rule against HTML you already have (cached samples, evals, offline debugging).
    public func scrape(url: URL, html: String, using loaded: LoadedRule) async -> ScrapeResult {
        let start = Date()
        guard let src = loaded.rule.staticExtractor else { return ScrapeResult(outcome: .failure("rule has no staticExtractor"), rule: loaded.rule, ruleSource: loaded.source, fetchedUrl: url) }
        do {
            let out = try await runStatic(body: Self.compileExtractorJS(argNames: "{dom, url, html}") + "\nlet __v = await __fn(__ctx); if (typeof __v === 'function') __v = await __v(__ctx); return __v;", extra: ["__src": src], url: url.absoluteString, html: html, timeout: options.staticExtractTimeout * 2)
            let o: ScrapeResult.Outcome
            switch out.state {
            case .success: o = (out.items ?? []).isEmpty ? .failure("extractor returned success with no items") : .success(out.items!)
            case .needsSignIn: o = loaded.rule.signIn.map { .needsSignIn($0) } ?? .failure("needs_sign_in without signIn spec")
            case .failure: o = .failure(out.error ?? "extractor failure")
            case .loadingOrUnknown: o = .failure("loading_or_unknown from static extractor")
            case .follow: o = out.url.flatMap(URL.init) .map { .follow($0) } ?? .failure("follow without url")
            }
            return ScrapeResult(outcome: o, rule: loaded.rule, ruleSource: loaded.source, fetchedUrl: url, durationMs: Int(Date().timeIntervalSince(start) * 1000), logs: out.debug.map { [$0] } ?? [])
        } catch {
            return ScrapeResult(outcome: .failure("\(error)"), rule: loaded.rule, ruleSource: loaded.source, fetchedUrl: url, durationMs: Int(Date().timeIntervalSince(start) * 1000))
        }
    }

    /// Fetch a URL's text with the engine's fetcher.
    public func fetchText(_ url: URL) async throws -> FetchResponse { try await fetcher.fetch(url) }

    /// Run arbitrary JS (async function body; `dom`, `url`, `html`, `SS` in scope) against fetched HTML in a blank webview.
    public func runStaticJS(url: URL, html: String, body: String, timeout: TimeInterval? = nil) async throws -> Any? {
        let view = await pool.leaseStatic()
        defer { Task { @MainActor in self.pool.release(view) } }
        try await view.loadBlank()
        let js = """
        const dom = SS.parseHTML(html, url); SS.__baseUrl = url; SS.__logs = [];
        const __r = await (async () => { \(body) })();
        return __r === undefined ? null : (typeof __r === 'string' ? __r : JSON.stringify(__r));
        """
        return try await view.callAsync(js, arguments: ["html": html, "url": url.absoluteString], timeout: timeout ?? options.staticExtractTimeout)
    }

    /// Load a page live and run arbitrary JS (async function body; `url`, `SS`, `document` in scope).
    public func runLiveJS(url: URL, body: String, cookiePolicy: CookiePolicy = .persistent, delay: TimeInterval = 1.5, timeout: TimeInterval? = nil) async throws -> Any? {
        let view = await pool.lease(policy: cookiePolicy)
        defer { Task { @MainActor in self.pool.release(view) } }
        try await view.load(url, timeout: timeout ?? options.webviewTimeout)
        try await Task.sleep(nanoseconds: UInt64(delay * 1e9))
        let js = """
        const url = location.href; SS.__baseUrl = url; SS.__logs = [];
        const __r = await (async () => { \(body) })();
        return __r === undefined ? null : (typeof __r === 'string' ? __r : JSON.stringify(__r));
        """
        return try await view.callAsync(js, timeout: timeout ?? options.webviewTimeout)
    }

    // MARK: - Internals

    /// JS that turns extractor source (passed as the `__src` argument) into a callable `__fn(ctx)`.
    /// Accepts: an async function body (uses `return`), a bare expression, or a function expression.
    /// Compiling at runtime (instead of splicing source into a template) keeps syntax errors catchable.
    static func compileExtractorJS(argNames: String) -> String {
        """
        const __AsyncFn = Object.getPrototypeOf(async function(){}).constructor;
        const __hasReturn = /(^|[\\s;{}])return\\b/.test(__src);
        let __fn = null, __compileErr = null;
        try { __fn = new __AsyncFn('__ctx', 'const \(argNames) = __ctx;\\n' + __src); } catch (e) { __compileErr = e; }
        if (!__fn || !__hasReturn) {
          try { const __v = (0, eval)('(' + __src + '\\n)'); if (typeof __v === 'function') __fn = __v; else if (!__hasReturn) __fn = async () => __v; }
          catch (e) { if (!__fn) throw new Error('extractor does not compile: ' + (__compileErr && __compileErr.message) + ' / ' + e.message); }
        }
        """
    }

    /// Kept for the sign-in checker path and tests: wraps source into a body that returns the extractor's value.
    static func wrapExtractor(_ src: String, argNames: String = "{dom, url, html}") -> String {
        let srcJSON = String(data: try! JSONSerialization.data(withJSONObject: [src]), encoding: .utf8)!.dropFirst().dropLast()
        return "const __src = \(srcJSON);\n" + compileExtractorJS(argNames: argNames) + "\nlet __v = await __fn(__ctx); if (typeof __v === 'function') __v = await __v(__ctx); return __v;"
    }

    func runStatic(body: String, extra: [String: Any], url: Any, html: String, timeout: TimeInterval, finalUrl: String? = nil, priority: FetchPriority = .normal) async throws -> ExtractOutput {
        let view = await pool.leaseStatic(priority: priority)
        defer { Task { @MainActor in self.pool.release(view) } }
        try await view.loadBlank()
        let urlString = (url as? URL)?.absoluteString ?? (url as? String) ?? ""
        let js = """
        const dom = html ? SS.parseHTML(html, url) : null; SS.__baseUrl = url; SS.__logs = [];
        const __ctx = {dom, url, html, finalUrl};
        \(extra.keys.map { "const \($0) = __ctx.\($0) = __extra.\($0);" }.joined(separator: "\n"))
        let __out;
        try { __out = await (async () => { \(body) })(); }
        catch (e) { __out = {state: 'failure', error: 'extractor threw: ' + (e && e.message ? e.message + ' | ' + String(e.stack || '').split('\\n').slice(0, 3).join(' ') : String(e))}; }
        if (!__out || typeof __out !== 'object') __out = {state: 'failure', error: 'extractor returned ' + typeof __out};
        __out.debug = SS.__logs.join('\\n') || undefined;
        return JSON.stringify(__out);
        """
        let v = try await view.callAsync(js, arguments: ["html": html, "url": urlString, "finalUrl": finalUrl ?? urlString, "__extra": extra], timeout: timeout)
        return try Self.decodeOutput(v)
    }

    func runDynamic(url: URL, pageUrl: URL, rule: Rule, src: String, priority: FetchPriority, logs: inout [String]) async throws -> ExtractOutput {
        let policy = rule.cookiePolicy ?? .persistent
        let leaseStart = Date()
        let view = await pool.lease(policy: policy, priority: priority)
        defer { Task { @MainActor in self.pool.release(view) } }
        let isOverflow = await MainActor.run { view.isOverflow }
        let total = TimeInterval(rule.timeoutMs ?? Int(options.webviewTimeout * 1000)) / 1000
        var deadline = Date().addingTimeInterval(total)
        logs.append("loading \(pageUrl) in webview (\(policy.rawValue) cookies, timeout \(total)s\(isOverflow ? ", temporary view" : ""); waited \(ms(since: leaseStart))ms for a webview)")
        do { try await view.load(pageUrl, timeout: total) } catch SuperscraperError.timeout {
            // Heavy pages sometimes never fire didFinish; the DOM is usually usable anyway. Give extraction a short window.
            logs.append("page load timed out; trying extraction anyway")
            deadline = max(deadline, Date().addingTimeInterval(min(8, total)))
        }
        let delay = TimeInterval(rule.initialDelayMs ?? 500) / 1000
        try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
        let targetJSON = String(data: try! JSONSerialization.data(withJSONObject: [url.absoluteString]), encoding: .utf8)!.dropFirst().dropLast()
        let js = """
        const url = \(targetJSON); const pageUrl = location.href; SS.__baseUrl = pageUrl; SS.__logs = [];
        const __ctx = {url, pageUrl, dom: document, html: null};
        let __out;
        try { __out = await (async () => { \(Self.wrapExtractor(src, argNames: "{url, pageUrl, dom}")) })(); }
        catch (e) { __out = {state: 'failure', error: 'extractor threw: ' + (e && e.message ? e.message + ' | ' + String(e.stack || '').split('\\n').slice(0, 3).join(' ') : String(e))}; }
        if (!__out || typeof __out !== 'object') __out = {state: 'failure', error: 'extractor returned ' + typeof __out};
        __out.debug = SS.__logs.join('\\n') || undefined;
        return JSON.stringify(__out);
        """
        var attempt = 0
        var lastOut = ExtractOutput(state: .loadingOrUnknown, items: nil, error: nil, debug: nil)
        while Date() < deadline {
            attempt += 1
            let remaining = deadline.timeIntervalSinceNow
            let v: Any?
            do { v = try await view.callAsync(js, timeout: max(1, min(remaining, 10))) }
            catch SuperscraperError.js(let m) {
                // The page may have navigated mid-evaluation; retry until the deadline.
                logs.append("attempt \(attempt): js error \(m)")
                try? await Task.sleep(nanoseconds: UInt64(options.pollInterval * 1e9)); continue
            }
            lastOut = try Self.decodeOutput(v)
            if lastOut.state != .loadingOrUnknown { logs.append("settled after \(attempt) attempt(s)"); return lastOut }
            try? await Task.sleep(nanoseconds: UInt64(options.pollInterval * 1e9))
        }
        logs.append("gave up after \(attempt) attempt(s)")
        return lastOut
    }

    static func decodeOutput(_ v: Any?) throws -> ExtractOutput {
        guard let s = v as? String, let d = s.data(using: .utf8) else { throw SuperscraperError.js("extractor produced no JSON") }
        do { return try JSONDecoder().decode(ExtractOutput.self, from: d) }
        catch {
            throw SuperscraperError.js("could not decode extractor output: \(error) — \(s.prefix(300))")
        }
    }

    private func ms(since d: Date) -> Int { Int(Date().timeIntervalSince(d) * 1000) }
}
