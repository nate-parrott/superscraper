import Foundation
import ArgumentParser
import SuperscraperEngine
import ZIPFoundation
import AppKit
import WebKit

// Locate the repo's Rules/ directory relative to the executable or CWD.
func defaultRulesDir() -> URL {
    let env = ProcessInfo.processInfo.environment["SUPERSCRAPER_RULES"]
    if let env { return URL(fileURLWithPath: env) }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<5 {
        let c = dir.appendingPathComponent("Rules")
        if FileManager.default.fileExists(atPath: c.appendingPathComponent("anyarticle.json").path) { return c }
        dir.deleteLastPathComponent()
    }
    var exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    for _ in 0..<6 { exe.deleteLastPathComponent(); let c = exe.appendingPathComponent("Rules"); if FileManager.default.fileExists(atPath: c.path) { return c } }
    return URL(fileURLWithPath: "Rules")
}

struct CommonOptions: ParsableArguments {
    @Option(name: .long, help: "Rules directory (default: ./Rules or $SUPERSCRAPER_RULES)") var rules: String?
    @Option(name: .long, help: "Webview pool size") var pool: Int = 2
    @Flag(name: .shortAndLong, help: "Verbose logs") var verbose = false

    @MainActor func makeEngine() -> SuperscraperEngine {
        var o = EngineOptions(); o.poolSize = pool; o.verbose = verbose
        return SuperscraperEngine(rulesDirectory: rules.map { URL(fileURLWithPath: $0) } ?? defaultRulesDir(), options: o)
    }
}

let jsonEncoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e }()
func printJSON<T: Encodable>(_ v: T) { print(String(data: try! jsonEncoder.encode(v), encoding: .utf8)!) }
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }
func eprint(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

// MARK: - Human-readable rendering

func render(_ items: [Item], full: Bool) -> String {
    var out = ""
    for item in items {
        switch item {
        case .article(let a):
            out += "# \(a.title)\n"
            if let h = a.heroImage { out += "hero: \(h)\n" }
            if let au = a.author { out += "author: \(au)\n" }
            if let d = a.publishedAt { out += "date: \(d)\n" }
            out += "\n\(a.markdown)\n"
        case .listing(let l):
            out += "LISTING\(l.title.map { ": \($0)" } ?? "") — \(l.items.count) items\n"
            for (i, it) in l.items.enumerated() {
                out += "\n[\(i + 1)] \(it.mainText ?? "(no text)")\n    \(it.url)\n"
                if let s = it.secondaryText { out += "    \(s.prefix(200))\n" }
                var meta: [String] = []
                if let a = it.author { meta.append("by \(a)") }
                if let d = it.publishedAt { meta.append(d) }
                if let c = it.commentsCount { meta.append("\(c) comments") }
                if let u = it.upvotesCount { meta.append("\(u) points") }
                if let c = it.commentsUrl { meta.append("comments: \(c)") }
                if !it.images.isEmpty { meta.append("\(it.images.count) image(s): \(it.images[0].url)") }
                if let e = it.embed { meta.append("embed: \(e.url)") }
                if it.inFeedHtml != nil { meta.append("inFeedHtml") }
                if let f = it.fullArticleContent { meta.append("full content: \(f.markdown.count) chars") }
                if !meta.isEmpty { out += "    \(meta.joined(separator: " · "))\n" }
                if full, let f = it.fullArticleContent { out += "    ---\n" + f.markdown.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n") + "\n" }
            }
        case .comments(let c):
            out += "COMMENTS\(c.title.map { ": \($0)" } ?? "") — \(c.comments.count)\n"
            for cm in c.comments {
                let indent = String(repeating: "  ", count: cm.depth ?? 0)
                out += "\n\(indent)• \(cm.author ?? "?")\(cm.upvotesCount.map { " (\($0))" } ?? "")\(cm.publishedAt.map { " \($0)" } ?? "")\n"
                out += cm.markdown.split(separator: "\n").map { indent + "  " + $0 }.joined(separator: "\n") + "\n"
            }
        }
    }
    return out
}

// MARK: - Commands

@main
struct Superscraper: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Superscraper CLI — scrape URLs with the rules repo, probe pages, run evals, build bundles.",
        subcommands: [Scrape.self, Rules.self, Fetch.self, Probe.self, JS.self, Sample.self, Eval.self, Bundle.self, SignIn.self]
    )
}

struct Scrape: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Scrape a URL using matching rules.")
    @OptionGroup var common: CommonOptions
    @Argument(help: "URL to scrape") var url: String
    @Option(name: .shortAndLong, help: "Target: article | stories_list | comments_list") var target: String?
    @Flag(name: .long, help: "Print JSON instead of a human summary") var json = false
    @Flag(name: .long, help: "Print full article content of listing items") var full = false
    @Option(name: .long, help: "Only use the rule file with this name (e.g. anyarticle.json)") var only: String?

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        let t = try target.map { s -> Target in guard let t = Target(rawValue: s) else { throw ValidationError("bad target \(s)") }; return t }
        let result: ScrapeResult
        if let only {
            guard let cfg = engine.rules.config(named: only) else { fail("no rule file \(only)") }
            let matching = cfg.rules.filter { $0.matches(u) && (t == nil || $0.target == t) }
            guard let r = matching.first else { fail("no rule in \(only) matches \(u)") }
            result = await engine.scrape(url: u, using: LoadedRule(rule: r, source: only))
        } else {
            result = await engine.scrape(url: u, target: t)
        }
        if common.verbose { result.logs.forEach { eprint("  \($0)") } }
        eprint("rule: \(result.ruleSource ?? "none") [\(result.rule?.target.rawValue ?? "-")] in \(result.durationMs)ms")
        switch result.outcome {
        case .success(let items):
            if json { printJSON(items) } else { print(render(items, full: full)) }
        case .needsSignIn(let s): fail("NEEDS SIGN IN: \(s.loginPageUrl) (required=\(s.required))")
        case .noMatchingRule: fail("no matching rule")
        case .follow(let u): fail("follow -> \(u) (unresolved)")
        case .failure(let why):
            result.logs.forEach { eprint("  \($0)") }
            fail("FAILED: \(why)")
        }
    }
}

struct Rules: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List/validate rule files, or show which rules match a URL.")
    @OptionGroup var common: CommonOptions
    @Argument(help: "Optional URL to match") var url: String?

    @MainActor mutating func run() async throws {
        let engine = common.makeEngine()
        if let url, let u = URL(string: url) {
            for r in engine.rules.rules(for: u, target: nil) {
                print("\(r.source)\t\(r.rule.target.rawValue)\t\(r.rule.effectiveMode.rawValue)\(r.rule.rssUrlScheme != nil ? " (rss)" : "")\t\(r.rule.urlRegex)")
            }
            return
        }
        var errors = 0
        for f in engine.rules.allFiles() {
            do {
                let cfg = try RuleStore.load(url: engine.rules.directory.appendingPathComponent(f))
                for r in cfg.rules {
                    if r.rssUrlScheme == nil && r.effectiveMode == .staticHTML && r.staticExtractor == nil { throw SuperscraperError.invalidRule("\(f): static rule without extractor") }
                    if r.effectiveMode == .webview && r.dynamicExtractor == nil { throw SuperscraperError.invalidRule("\(f): webview rule without extractor") }
                }
                print("\(f)\t\(cfg.rules.count) rule(s): " + cfg.rules.map { "\($0.target.rawValue)/\($0.rssUrlScheme != nil ? "rss" : $0.effectiveMode.rawValue)" }.joined(separator: ", "))
            } catch { errors += 1; print("\(f)\tERROR: \(error)") }
        }
        if errors > 0 { fail("\(errors) invalid rule file(s)") }
    }
}

struct Fetch: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Fetch a URL with the engine's user agent and print the body.")
    @OptionGroup var common: CommonOptions
    @Argument var url: String
    @Flag(name: .long, help: "Load in a live webview and dump the rendered DOM instead") var live = false
    @Option(name: .long, help: "Seconds to wait after load (live mode)") var wait: Double = 2
    @Option(name: .shortAndLong, help: "Write to file") var output: String?

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        let text: String
        if live {
            text = try await engine.runLiveJS(url: u, body: "return document.documentElement.outerHTML", delay: wait) as? String ?? ""
        } else {
            let r = try await engine.fetchText(u)
            eprint("HTTP \(r.statusCode) \(r.contentType ?? "") final=\(r.finalURL) \(r.data.count) bytes")
            text = r.text
        }
        if let output { try text.write(toFile: output, atomically: true, encoding: .utf8); eprint("wrote \(output)") } else { print(text) }
    }
}

struct Probe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print a structural outline of a page (repeated element groups, link lists, main content candidates) to help write rules.")
    @OptionGroup var common: CommonOptions
    @Argument var url: String
    @Flag(name: .long, help: "Render in a live webview first") var live = false
    @Option(name: .long, help: "Seconds to wait after load (live mode)") var wait: Double = 2
    @Option(name: .long, help: "Depth of DOM outline") var depth: Int = 4
    @Option(name: .long, help: "CSS selector to outline (default: body)") var selector: String = "body"

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        let js = """
        const root = dom.querySelector(sel) || dom.body;
        const lines = [];
        const desc = (el) => { let s = el.tagName.toLowerCase(); if (el.id) s += '#' + el.id; const cls = (el.getAttribute('class')||'').trim().split(/\\s+/).filter(Boolean).slice(0,4); if (cls.length) s += '.' + cls.join('.'); for (const a of ['role','data-testid','itemprop','itemtype','aria-label']) { const v = el.getAttribute(a); if (v) s += `[${a}=${v.slice(0,40)}]`; } return s; };
        const textLen = (el) => (el.textContent||'').replace(/\\s+/g,' ').trim().length;
        const walk = (el, d) => {
          if (d > maxDepth) return;
          if (['SCRIPT','STYLE','NOSCRIPT','SVG','PATH'].includes(el.tagName)) return;
          const kids = Array.from(el.children).filter(c => !['SCRIPT','STYLE','NOSCRIPT','SVG'].includes(c.tagName));
          const tl = textLen(el); const links = el.querySelectorAll('a[href]').length; const imgs = el.querySelectorAll('img').length; const ps = el.querySelectorAll('p').length;
          lines.push('  '.repeat(d) + desc(el) + `  {text:${tl} p:${ps} a:${links} img:${imgs} kids:${kids.length}}`);
          // Collapse repeated siblings: show first 2 of a run of same-shaped children.
          const groups = new Map();
          for (const k of kids) { const key = k.tagName + '.' + (k.getAttribute('class')||'').split(/\\s+/).slice(0,2).join('.'); groups.set(key, (groups.get(key)||0)+1); }
          const shown = new Map();
          for (const k of kids) { const key = k.tagName + '.' + (k.getAttribute('class')||'').split(/\\s+/).slice(0,2).join('.'); const n = (shown.get(key)||0); shown.set(key, n+1); if (n >= 2) { if (n === 2) lines.push('  '.repeat(d+1) + `... ${groups.get(key)-2} more ${key}`); continue; } walk(k, d+1); }
        };
        walk(root, 0);
        const meta = SS.docMeta(dom, url);
        const ld = SS.jsonLd(dom).map(o => o['@type']).flat();
        const feeds = SS.qa(dom, 'link[type*="rss"], link[type*="atom"], link[type*="json"][rel="alternate"]').map(l => (l.getAttribute('type')||'') + ' ' + SS.absUrl(l.getAttribute('href'), url));
        return ['META: ' + JSON.stringify({title: meta.title, hero: meta.heroImage, author: meta.author, date: meta.publishedAt, site: meta.siteName, jsonLd: ld}), 'FEEDS: ' + (feeds.join(' ; ') || 'none'), ...lines].join('\\n');
        """
        let out: Any?
        if live {
            out = try await engine.runLiveJS(url: u, body: "const dom = document; const sel = \(jsString(selector)); const maxDepth = \(depth);\n" + js, delay: wait)
        } else {
            let r = try await engine.fetchText(u)
            eprint("HTTP \(r.statusCode) \(r.data.count) bytes final=\(r.finalURL)")
            out = try await engine.runStaticJS(url: u, html: r.text, body: "const sel = \(jsString(selector)); const maxDepth = \(depth);\n" + js)
        }
        print(out as? String ?? "")
    }
}

func jsString(_ s: String) -> String { String(data: try! JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)!.dropFirst().dropLast().description }

struct JS: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Run JS (async function body; `dom`, `url`, `html`, `SS` in scope) against a fetched page or live webview.")
    @OptionGroup var common: CommonOptions
    @Argument var url: String
    @Argument(help: "JS body, or @path/to/file.js") var js: String
    @Flag(name: .long, help: "Run inside a live webview (dynamic)") var live = false
    @Flag(name: .long, help: "Use ephemeral cookies for live mode") var ephemeral = false
    @Option(name: .long, help: "Seconds to wait after load (live mode)") var wait: Double = 2
    @Option(name: .long, help: "Path to an HTML file to use instead of fetching") var html: String?

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        let src = js.hasPrefix("@") ? try String(contentsOfFile: String(js.dropFirst()), encoding: .utf8) : js
        let inner = src.range(of: #"(^|[\s;{}])return\b"#, options: .regularExpression) != nil ? src : "return (\(src));"
        let body = "const __r = await (async () => { \(inner) })(); return JSON.stringify({result: __r === undefined ? null : __r, logs: SS.__logs});"
        let out: Any?
        if live { out = try await engine.runLiveJS(url: u, body: body, cookiePolicy: ephemeral ? .ephemeral : .persistent, delay: wait) }
        else {
            let text: String
            if let html { text = try String(contentsOfFile: html, encoding: .utf8) } else { text = try await engine.fetchText(u).text }
            out = try await engine.runStaticJS(url: u, html: text, body: body)
        }
        guard let s = out as? String, let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { print(out as? String ?? String(describing: out)); return }
        for l in (o["logs"] as? [String]) ?? [] { eprint("  log: \(l)") }
        let r = o["result"]
        if let str = r as? String { print(str) }
        else if let r, !(r is NSNull) { print(String(data: try JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), encoding: .utf8)!) }
        else { print("null") }
    }
}

// MARK: - Evals

struct SampleMeta: Codable { var url: String; var name: String; var note: String? }

struct Sample: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Cache a page's HTML into Evals/samples/<name>/ with a draft expected.md (from the current extractor) for you to correct.")
    @OptionGroup var common: CommonOptions
    @Argument var url: String
    @Option(name: .shortAndLong) var name: String
    @Option(name: .long, help: "Samples dir") var dir: String = "Evals/samples"
    @Flag(name: .long, help: "Overwrite expected.md if it exists") var force = false
    @Flag(name: .long, help: "Don't write a draft expected.md from the current extractor (for holdout sets graded independently)") var noDraft = false
    @Flag(name: .long, help: "Also write page.txt: the page's visible text with scripts/styles/tags stripped, one block per line (input for an LLM grader)") var text = false

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        let folder = URL(fileURLWithPath: dir).appendingPathComponent(name)
        if text {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let r = try await engine.fetchText(u)
            try r.text.write(to: folder.appendingPathComponent("page.html"), atomically: true, encoding: .utf8)
            try jsonEncoder.encode(SampleMeta(url: url, name: name)).write(to: folder.appendingPathComponent("meta.json"))
            let body = """
            for (const el of dom.querySelectorAll('script, style, noscript, template, svg, iframe, [hidden], [aria-hidden="true"]')) el.remove();
            for (const el of dom.querySelectorAll('[style]')) { if (/display\\s*:\\s*none|visibility\\s*:\\s*hidden/i.test(el.getAttribute('style') || '')) el.remove(); }
            const md = SS.toMarkdown(dom.body, { baseUrl: url, keepImages: false, keepLinks: false });
            return md.split(/\\n+/).map((l) => l.replace(/[#>*_`\\-]+\\s*/g, (m) => /^[#>]/.test(m) ? '' : m).trim()).filter(Boolean).join('\\n');
            """
            let txt = (try await engine.runStaticJS(url: u, html: r.text, body: body, timeout: 30) as? String) ?? ""
            try txt.write(to: folder.appendingPathComponent("page.txt"), atomically: true, encoding: .utf8)
            eprint("saved \(folder.path) (\(r.data.count) bytes html, \(txt.count) chars text)")
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let r = try await engine.fetchText(u)
        try r.text.write(to: folder.appendingPathComponent("page.html"), atomically: true, encoding: .utf8)
        try jsonEncoder.encode(SampleMeta(url: url, name: name)).write(to: folder.appendingPathComponent("meta.json"))
        let expected = folder.appendingPathComponent("expected.md")
        if !noDraft && (force || !FileManager.default.fileExists(atPath: expected.path)) {
            let res = await runAnyArticle(engine: engine, url: u, html: r.text)
            if case .success(let items) = res.outcome, case .article(let a) = items[0] {
                try "# \(a.title)\n\n\(a.markdown)\n".write(to: expected, atomically: true, encoding: .utf8)
            } else { try "".write(to: expected, atomically: true, encoding: .utf8) }
        }
        eprint("saved \(folder.path) (\(r.data.count) bytes)")
    }
}

@MainActor
func runAnyArticle(engine: SuperscraperEngine, url: URL, html: String) async -> ScrapeResult {
    guard let cfg = engine.rules.config(named: "anyarticle.json"), let rule = cfg.rules.first else {
        return ScrapeResult(outcome: .failure("no anyarticle.json"), rule: nil, ruleSource: nil, fetchedUrl: url, durationMs: 0, logs: [])
    }
    return await engine.scrape(url: url, html: html, using: LoadedRule(rule: rule, source: "anyarticle.json"))
}

/// Wraps Postlight Mercury (the `mercury.web.js` bundle shipped in Reeeed) as a static extractor, so it can be
/// scored by `eval` under exactly the same conditions as anyarticle (same webview, same Markdown conversion, same scorer).
func runMercury(engine: SuperscraperEngine, url: URL, html: String, mercuryJS: String) async -> ScrapeResult {
    let srcJSON = String(data: try! JSONSerialization.data(withJSONObject: [mercuryJS]), encoding: .utf8)!.dropFirst().dropLast()
    let body = """
    const Mercury = (new Function(\(srcJSON) + '\\n;return Mercury;'))();
    const __out = await (async () => {
      let r;
      try { r = await Mercury.parse(url, {html}); } catch (e) { return SS.failure('mercury threw: ' + e); }
      if (!r || !r.content) return SS.failure('mercury returned no content');
      const meta = SS.docMeta(dom, url);
      const markdown = SS.toMarkdown(r.content, {baseUrl: url, dropHeroUrl: meta.hero});
      if (SS.ws(markdown).length < 200) return SS.failure('mercury content too short (' + SS.ws(markdown).length + ' chars)');
      return SS.success(SS.article({title: r.title || meta.title || '', markdown, heroImage: r.lead_image_url || meta.hero, author: r.author, publishedAt: r.date_published, excerpt: r.excerpt}));
    })();
    return JSON.stringify(__out);
    """
    let start = Date()
    do {
        guard let s = try await engine.runStaticJS(url: url, html: html, body: body, timeout: 30) as? String, let d = s.data(using: .utf8) else {
            return ScrapeResult(outcome: .failure("mercury: no output"), ruleSource: "mercury", fetchedUrl: url)
        }
        let out = try JSONDecoder().decode(ExtractOutput.self, from: d)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        if out.state == .success, let items = out.items, !items.isEmpty { return ScrapeResult(outcome: .success(items), ruleSource: "mercury", fetchedUrl: url, durationMs: ms) }
        return ScrapeResult(outcome: .failure(out.error ?? "mercury: \(out.state)"), ruleSource: "mercury", fetchedUrl: url, durationMs: ms)
    } catch { return ScrapeResult(outcome: .failure("mercury threw: \(error)"), ruleSource: "mercury", fetchedUrl: url) }
}

struct Eval: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Run the anyarticle extractor over cached samples and score against expected.md.")
    @OptionGroup var common: CommonOptions
    @Option(name: .long) var dir: String = "Evals/samples"
    @Option(name: .long, help: "Only run samples whose name contains this") var filter: String?
    @Flag(name: .long, help: "Write actual.md next to each sample") var write = false
    @Flag(name: .long, help: "Print a word-level diff of missing/extra content") var diff = false
    @Option(name: .long, help: "anyarticle (default) or mercury (Postlight Mercury via Reeeed's mercury.web.js, for comparison)") var extractor: String = "anyarticle"
    @Option(name: .long, help: "Path to mercury.web.js (for --extractor mercury)") var mercuryJs: String = "../reeeed/Sources/Reeeed/JS/mercury.web.js"

    @MainActor mutating func run() async throws {
        let engine = common.makeEngine()
        var mercurySrc: String?
        if extractor == "mercury" {
            guard let s = try? String(contentsOfFile: mercuryJs, encoding: .utf8) else { fail("cannot read \(mercuryJs)") }
            mercurySrc = s
        } else if extractor != "anyarticle" { fail("unknown extractor \(extractor)") }
        let root = URL(fileURLWithPath: dir)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        var rows: [(String, Double, Double, Double, String)] = []
        for n in names where filter == nil || n.contains(filter!) {
            let folder = root.appendingPathComponent(n)
            guard let meta = try? JSONDecoder().decode(SampleMeta.self, from: Data(contentsOf: folder.appendingPathComponent("meta.json"))),
                  let html = try? String(contentsOf: folder.appendingPathComponent("page.html"), encoding: .utf8),
                  let expected = try? String(contentsOf: folder.appendingPathComponent("expected.md"), encoding: .utf8), let u = URL(string: meta.url) else { continue }
            let res = mercurySrc == nil
                ? await runAnyArticle(engine: engine, url: u, html: html)
                : await runMercury(engine: engine, url: u, html: html, mercuryJS: mercurySrc!)
            var actual = ""
            var note = ""
            if case .success(let items) = res.outcome, case .article(let a) = items[0] {
                actual = "# \(a.title)\n\n\(a.markdown)\n"
                note = "title=\(a.title.prefix(40))\(a.heroImage != nil ? " hero" : "")"
            } else if case .failure(let why) = res.outcome { note = "FAIL: \(why.prefix(80))" }
            if write { try? actual.write(to: folder.appendingPathComponent(extractor == "mercury" ? "actual-mercury.md" : "actual.md"), atomically: true, encoding: .utf8) }
            let (p, r, f) = score(expected: expected, actual: actual)
            rows.append((n, p, r, f, note))
            if diff { printDiff(expected: expected, actual: actual) }
        }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }
        print("\(pad("sample", 28))   prec recall     f1  note")
        var sumF = 0.0, sumR = 0.0, sumP = 0.0
        for r in rows { print("\(pad(r.0, 28)) \(String(format: "%6.2f %6.2f %6.2f", r.1, r.2, r.3))  \(r.4)"); sumP += r.1; sumR += r.2; sumF += r.3 }
        if !rows.isEmpty { print("\(pad("MEAN", 28)) \(String(format: "%6.2f %6.2f %6.2f", sumP / Double(rows.count), sumR / Double(rows.count), sumF / Double(rows.count)))  (\(rows.count) samples)") }
    }

    func tokens(_ s: String) -> [String] {
        // Strip markdown syntax & URLs, keep words.
        let cleaned = s.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\]\([^)]*\)"#, with: "]", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        return cleaned.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 }
    }
    func score(expected: String, actual: String) -> (Double, Double, Double) {
        let e = tokens(expected), a = tokens(actual)
        if e.isEmpty || a.isEmpty { return (0, 0, 0) }
        var bag: [String: Int] = [:]
        for t in e { bag[t, default: 0] += 1 }
        var hit = 0
        for t in a { if let c = bag[t], c > 0 { bag[t] = c - 1; hit += 1 } }
        let p = Double(hit) / Double(a.count), r = Double(hit) / Double(e.count)
        let f = p + r == 0 ? 0 : 2 * p * r / (p + r)
        return (p, r, f)
    }
    func printDiff(expected: String, actual: String) {
        let e = Set(tokens(expected)), a = Set(tokens(actual))
        let missing = Array(e.subtracting(a)).sorted().prefix(60), extra = Array(a.subtracting(e)).sorted().prefix(60)
        print("  missing: \(missing.joined(separator: " "))")
        print("  extra:   \(extra.joined(separator: " "))")
    }
}

struct Bundle: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build the rules bundle zip (validates rules first).")
    @OptionGroup var common: CommonOptions
    @Option(name: .shortAndLong) var output: String = "dist/superscraper-rules.zip"

    @MainActor mutating func run() async throws {
        let engine = common.makeEngine()
        for f in engine.rules.allFiles() { _ = try RuleStore.load(url: engine.rules.directory.appendingPathComponent(f)) }
        let out = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.zipItem(at: engine.rules.directory, to: out, shouldKeepParent: false)
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        print("wrote \(out.path) (\(size) bytes, \(engine.rules.allFiles().count) rule files)")
    }
}

struct SignIn: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check sign-in state for the rule matching a URL (uses the persistent cookie store). With --interactive, opens a window on that same cookie store so you can log in; the CLI's webview rules then run signed in.")
    @OptionGroup var common: CommonOptions
    @Argument(help: "A URL on the site (used to find the rule's signIn spec), or any login page URL with --interactive") var url: String
    @Flag(name: .shortAndLong, help: "Open a visible browser window on the CLI's persistent cookie store; polls the rule's checker and exits once signed in (or when you close the window)") var interactive = false
    @Flag(name: .long, help: "Clear all cookies/site data from the CLI's persistent store first") var reset = false

    @MainActor mutating func run() async throws {
        guard let u = URL(string: url) else { fail("bad url") }
        let engine = common.makeEngine()
        if reset {
            let store = WKWebsiteDataStore.default()
            let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records)
            eprint("cleared \(records.count) site data records")
        }
        let match = engine.rules.rules(for: u, target: nil).first(where: { $0.rule.signIn != nil })
        if !interactive {
            guard let r = match, let s = r.rule.signIn else { fail("no rule with signIn matches (use --interactive to log in to any page anyway)") }
            let st = await engine.checkSignInState(s)
            print("\(r.source): \(st.rawValue) (login page \(s.loginPageUrl), required=\(s.required))")
            return
        }
        let spec = match?.rule.signIn
        let page = spec.flatMap { URL(string: $0.loginPageUrl) } ?? u
        eprint(spec == nil ? "no signIn rule for this host; opening \(page) — close the window when you're done" : "opening \(page) — sign in; the window closes itself once the rule's checker reports signed_in")
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let cfg = WKWebViewConfiguration(); cfg.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = superscraperUserAgent
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "superscraper sign-in — \(page.host ?? "")"
        window.contentView = webView
        window.center(); window.makeKeyAndOrderFront(nil)
        let closer = WindowCloser(); window.delegate = closer
        app.activate(ignoringOtherApps: true)
        webView.load(URLRequest(url: page))
        var finalState = "unknown"
        let poller = Task { @MainActor in
            var lastState = ""
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if closer.closed { break }
                guard let spec else { continue }
                let st = (try? await SuperscraperEngine.evaluateSignInChecker(spec, in: webView)) ?? .unknown
                if st.rawValue != lastState { eprint("state: \(st.rawValue)"); lastState = st.rawValue }
                if st == .signedIn { finalState = st.rawValue; break }
            }
            // Give WebKit a moment to flush cookies to disk before we quit.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            app.stop(nil)
            app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        }
        app.run()
        poller.cancel()
        if spec != nil, finalState == "unknown", let spec { finalState = ((try? await SuperscraperEngine.evaluateSignInChecker(spec, in: webView)) ?? .unknown).rawValue }
        print(spec == nil ? "closed" : "\(match!.source): \(finalState)")
    }
}

final class WindowCloser: NSObject, NSWindowDelegate {
    var closed = false
    func windowWillClose(_ notification: Notification) { closed = true }
}
