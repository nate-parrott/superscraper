import AppKit
import SwiftUI
import WebKit
import SuperscraperEngine

// Superscraper Testbed — a deliberately tiny macOS app (run with `swift run SuperscraperTestbed`).
// Paste a URL, pick a target, scrape it; see listings and extracted articles; sign in when a rule asks;
// "Report problem" writes a JSON report into <repo>/errors for later debugging.

let repoRoot: URL = {
    if let env = ProcessInfo.processInfo.environment["SUPERSCRAPER_REPO"] { return URL(fileURLWithPath: env) }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 { if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Rules/anyarticle.json").path) { return dir }; dir.deleteLastPathComponent() }
    return URL(fileURLWithPath: "/Users/nparrott/Documents/SW/superscraper")
}()

@MainActor
final class Model: ObservableObject {
    @Published var urlText = "https://news.ycombinator.com/"
    @Published var target: String = "auto"
    @Published var status = "Ready. Rules from \(repoRoot.appendingPathComponent("Rules").path)"
    @Published var result: ScrapeResult?
    @Published var selectedArticle: ArticleContent?
    @Published var signInSpec: SignInSpec?
    @Published var busy = false
    @Published var lastReportPath: String?
    let engine: SuperscraperEngine
    var history: [String] = []

    init() {
        var o = EngineOptions(); o.poolSize = 2
        engine = SuperscraperEngine(rulesDirectory: repoRoot.appendingPathComponent("Rules"), options: o)
    }

    func scrape(_ urlString: String? = nil, target override: Target? = nil) {
        let text = urlString ?? urlText
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)) else { status = "Invalid URL"; return }
        if urlString != nil { history.append(urlText); urlText = text }
        engine.rules.invalidate() // pick up rule edits without restarting
        busy = true; status = "Scraping…"; selectedArticle = nil
        let t = override ?? Target(rawValue: target)
        Task {
            let r = await engine.scrape(url: url, target: t)
            self.result = r
            self.busy = false
            switch r.outcome {
            case .success(let items):
                self.status = "OK via \(r.ruleSource ?? "?") in \(r.durationMs)ms"
                if items.count == 1, case .article(let a) = items[0] { self.selectedArticle = a }
            case .needsSignIn(let spec): self.status = "Needs sign-in: \(spec.loginPageUrl)"; self.signInSpec = spec
            case .noMatchingRule: self.status = "No matching rule"
            case .failure(let why): self.status = "Failed: \(why)"
            case .follow(let u): self.status = "Unresolved follow to \(u)"
            }
        }
    }

    func goBack() { if let last = history.popLast() { urlText = last; scrape() } }

    func reportProblem(note: String) {
        let dir = repoRoot.appendingPathComponent("errors")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let host = URL(string: urlText)?.host ?? "unknown"
        let file = dir.appendingPathComponent("\(stamp)-\(host).json")
        var outcome = "none"
        var items: Any = []
        if let r = result {
            switch r.outcome {
            case .success(let its): outcome = "success"; items = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(its))) ?? []
            case .needsSignIn(let s): outcome = "needs_sign_in: \(s.loginPageUrl)"
            case .noMatchingRule: outcome = "no_matching_rule"
            case .failure(let why): outcome = "failure: \(why)"
            case .follow(let u): outcome = "follow: \(u)"
            }
        }
        let report: [String: Any] = [
            "url": urlText, "target": target, "note": note, "date": stamp,
            "rule": result?.ruleSource ?? "", "outcome": outcome, "logs": result?.logs ?? [], "durationMs": result?.durationMs ?? 0,
            "items": items,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: file)
            lastReportPath = file.path
            status = "Report written to errors/\(file.lastPathComponent)"
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: Model
    @State private var note = ""
    @State private var showReport = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("←") { model.goBack() }.disabled(model.history.isEmpty)
                TextField("URL", text: $model.urlText, onCommit: { model.scrape() }).textFieldStyle(.roundedBorder)
                Picker("", selection: $model.target) {
                    Text("auto").tag("auto"); Text("article").tag("article"); Text("stories").tag("stories_list"); Text("comments").tag("comments_list")
                }.frame(width: 110)
                Button(model.busy ? "…" : "Scrape") { model.scrape() }.keyboardShortcut(.defaultAction).disabled(model.busy)
                Button("Report problem") { showReport = true }
            }.padding(8)
            Divider()
            content
            Divider()
            HStack { Text(model.status).font(.caption).lineLimit(2).textSelection(.enabled); Spacer() }.padding(6)
        }
        .frame(minWidth: 800, minHeight: 600)
        .sheet(item: $model.signInSpec) { spec in SignInSheet(spec: spec) { model.signInSpec = nil; model.scrape() } }
        .sheet(isPresented: $showReport) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What went wrong?").font(.headline)
                TextEditor(text: $note).frame(height: 100)
                HStack { Spacer(); Button("Cancel") { showReport = false }; Button("Write report") { model.reportProblem(note: note); note = ""; showReport = false }.keyboardShortcut(.defaultAction) }
            }.padding().frame(width: 420)
        }
    }

    @ViewBuilder var content: some View {
        if let a = model.selectedArticle {
            ArticleView(article: a)
        } else if let r = model.result, case .success(let items) = r.outcome {
            List {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    switch item {
                    case .article(let a): Button(a.title) { model.selectedArticle = a }
                    case .listing(let l): ForEach(l.items, id: \.id) { it in ListingRow(item: it, model: model) }
                    case .comments(let c): ForEach(c.comments, id: \.id) { cm in CommentRow(comment: cm) }
                    }
                }
            }
        } else {
            VStack { Spacer(); Text(model.busy ? "Loading…" : "Paste a URL and press Scrape.").foregroundColor(.secondary); Spacer() }
        }
    }
}

struct ListingRow: View {
    let item: ListingItem
    let model: Model
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let img = item.images.first, let u = URL(string: img.url) {
                AsyncImage(url: u) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.gray.opacity(0.2) }.frame(width: 64, height: 64).clipped().cornerRadius(6)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.mainText ?? item.url).font(.body).lineLimit(3)
                if let s = item.secondaryText { Text(s).font(.caption).foregroundColor(.secondary).lineLimit(2) }
                HStack(spacing: 8) {
                    if let a = item.author { Text(a).font(.caption2) }
                    if let d = item.publishedAt { Text(d.prefix(10)).font(.caption2) }
                    if let c = item.commentsCount { Text("\(c) comments").font(.caption2) }
                    if let u = item.upvotesCount { Text("\(u) pts").font(.caption2) }
                    if let e = item.embed { Text("embed: \(e.text.prefix(40))").font(.caption2).foregroundColor(.blue) }
                }.foregroundColor(.secondary)
                HStack {
                    Button("Open article") { if let f = item.fullArticleContent { model.selectedArticle = f } else { model.scrape(item.url, target: .article) } }.font(.caption)
                    if let c = item.commentsUrl { Button("Comments") { model.scrape(c, target: .commentsList) }.font(.caption) }
                    Text(item.url).font(.caption2).foregroundColor(.secondary).lineLimit(1).textSelection(.enabled)
                }
            }
        }.padding(.vertical, 4)
    }
}

struct CommentRow: View {
    let comment: Comment
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(comment.author ?? "?").font(.caption).bold(); if let u = comment.upvotesCount { Text("\(u) pts").font(.caption2) }; if let d = comment.publishedAt { Text(d.prefix(16)).font(.caption2) } }.foregroundColor(.secondary)
            Text(comment.markdown).font(.body).textSelection(.enabled)
        }.padding(.leading, CGFloat(comment.depth ?? 0) * 16).padding(.vertical, 3)
    }
}

struct ArticleView: View {
    let article: ArticleContent
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(article.title).font(.title).bold()
                HStack { if let a = article.author { Text(a) }; if let d = article.publishedAt { Text(d.prefix(10)) } }.font(.caption).foregroundColor(.secondary)
                if let h = article.heroImage, let u = URL(string: h) {
                    AsyncImage(url: u) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.gray.opacity(0.2).frame(height: 200) }.frame(maxHeight: 360)
                }
                Text(renderMarkdown(article.markdown)).textSelection(.enabled).font(.body)
            }.padding(16).frame(maxWidth: 760, alignment: .leading)
        }
    }
    func renderMarkdown(_ md: String) -> AttributedString {
        (try? AttributedString(markdown: md, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(md)
    }
}

extension SignInSpec: Identifiable { public var id: String { loginPageUrl } }

/// Visible WKWebView on the shared (persistent) data store — the same cookies the engine's persistent webviews use.
struct SignInSheet: View {
    let spec: SignInSpec
    let done: () -> Void
    @State private var state = "checking…"
    @State private var webView = WKWebView(frame: .zero, configuration: { let c = WKWebViewConfiguration(); c.websiteDataStore = .default(); return c }())
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Sign in, then press Done. State: \(state)").font(.caption); Spacer(); Button("Check") { check() }; Button("Done") { done() }.keyboardShortcut(.defaultAction) }.padding(8)
            WebViewRepresentable(webView: webView, url: URL(string: spec.loginPageUrl)!, onLoad: { check() })
        }.frame(width: 900, height: 700)
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 3_000_000_000); check() } }
    }
    func check() {
        Task { @MainActor in
            let s = (try? await SuperscraperEngine.evaluateSignInChecker(spec, in: webView)) ?? .unknown
            state = s.rawValue
        }
    }
}

struct WebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView
    let url: URL
    let onLoad: () -> Void
    func makeNSView(context: Context) -> WKWebView {
        webView.customUserAgent = superscraperUserAgent
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onLoad: onLoad) }
    final class Coord: NSObject, WKNavigationDelegate {
        let onLoad: () -> Void
        init(onLoad: @escaping () -> Void) { self.onLoad = onLoad }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoad() }
    }
}

// MARK: - App bootstrap (no bundle; works from `swift run`)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let model = Model()
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu = NSMenu(); let appItem = NSMenuItem(); menu.addItem(appItem)
        let sub = NSMenu(); sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); appItem.submenu = sub
        let edit = NSMenuItem(); menu.addItem(edit); let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Superscraper Testbed"
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
