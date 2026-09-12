import Foundation

/// A rule together with where it came from (file name), for debugging and error reports.
public struct LoadedRule: Sendable {
    public var rule: Rule
    public var source: String
    public init(rule: Rule, source: String) { self.rule = rule; self.source = source }
}

/// Loads rule configs from a directory using the domain-file naming scheme:
///   nytimes__com.json      -> exact host nytimes.com (and www.nytimes.com)
///   __tumblr__com.json     -> any subdomain of tumblr.com (leading __ == wildcard)
///   anyarticle.json        -> heuristic fallback for `article` targets on any site
/// Rule JSON may reference JS files next to it via `staticExtractorFile` / `dynamicExtractorFile` /
/// `signIn.signInStateCheckerFile`; the loader inlines them.
public final class RuleStore: @unchecked Sendable {
    public private(set) var directory: URL
    private var cache: [String: ScraperConfig?] = [:]
    private let lock = NSLock()

    public init(directory: URL) { self.directory = directory }

    public func setDirectory(_ url: URL) { lock.lock(); directory = url; cache = [:]; lock.unlock() }
    public func invalidate() { lock.lock(); cache = [:]; lock.unlock() }

    public static func fileName(forHost host: String, wildcard: Bool) -> String {
        (wildcard ? "__" : "") + host.replacingOccurrences(of: ".", with: "__") + ".json"
    }

    /// Candidate file names for a host, most specific first.
    public static func candidateFiles(for host: String) -> [String] {
        var h = host.lowercased()
        var out: [String] = [fileName(forHost: h, wildcard: false)]
        if h.hasPrefix("www.") { h = String(h.dropFirst(4)); out.append(fileName(forHost: h, wildcard: false)) }
        var parts = h.split(separator: ".").map(String.init)
        while parts.count >= 2 {
            out.append(fileName(forHost: parts.joined(separator: "."), wildcard: true))
            parts.removeFirst()
        }
        return out
    }

    public func config(named file: String) -> ScraperConfig? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[file] { return c }
        let url = directory.appendingPathComponent(file)
        let cfg = try? Self.load(url: url)
        cache[file] = cfg
        return cfg
    }

    public static func load(url: URL) throws -> ScraperConfig {
        let data = try Data(contentsOf: url)
        var cfg = try JSONDecoder().decode(ScraperConfig.self, from: data)
        let dir = url.deletingLastPathComponent()
        for i in cfg.rules.indices {
            if let f = cfg.rules[i].staticExtractorFile, cfg.rules[i].staticExtractor == nil {
                cfg.rules[i].staticExtractor = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            }
            if let f = cfg.rules[i].dynamicExtractorFile, cfg.rules[i].dynamicExtractor == nil {
                cfg.rules[i].dynamicExtractor = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            }
            if var s = cfg.rules[i].signIn, s.signInStateChecker.hasPrefix("@file:") {
                let f = String(s.signInStateChecker.dropFirst(6))
                s.signInStateChecker = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
                cfg.rules[i].signIn = s
            }
            _ = try NSRegularExpression(pattern: cfg.rules[i].urlRegex)
        }
        return cfg
    }

    /// All site-specific rules that match `url`, most specific file first, in file order. Does not include anyarticle.
    public func siteRules(for url: URL) -> [LoadedRule] {
        guard let host = url.host else { return [] }
        var out: [LoadedRule] = []
        for f in Self.candidateFiles(for: host) {
            guard let cfg = config(named: f) else { continue }
            for r in cfg.rules where r.matches(url) { out.append(LoadedRule(rule: r, source: f)) }
        }
        return out
    }

    public func anyArticleRules() -> [LoadedRule] {
        (config(named: "anyarticle.json")?.rules ?? []).map { LoadedRule(rule: $0, source: "anyarticle.json") }
    }

    /// Feed autodiscovery fallback (RSS/Atom/JSON Feed URLs, or pages that advertise one).
    public func anyFeedRules() -> [LoadedRule] {
        (config(named: "anyfeed.json")?.rules ?? []).map { LoadedRule(rule: $0, source: "anyfeed.json") }
    }

    /// Rules applicable to `url`, optionally filtered to a target. Fallbacks are appended last:
    /// anyarticle.json for `article`, anyfeed.json for `stories_list`.
    public func rules(for url: URL, target: Target?) -> [LoadedRule] {
        var out = siteRules(for: url)
        if let t = target { out = out.filter { $0.rule.target == t } }
        if target == nil || target == .article {
            out += anyArticleRules().filter { $0.rule.matches(url) }
        }
        if target == nil || target == .storiesList {
            out += anyFeedRules().filter { $0.rule.matches(url) }
        }
        return out
    }

    public func allFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
    }
}
