import Foundation
import WebKit
#if canImport(UIKit)
import UIKit
#endif

/// The one user agent used everywhere (engine, CLI, iOS, macOS). Desktop Safari gets the most complete HTML
/// from most sites while still being a first-class, non-suspicious browser.
public let superscraperUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

/// A headless WKWebView: muted, no dialogs, no permission prompts, no new windows.
@MainActor
public final class HeadlessWebView: NSObject, WKNavigationDelegate, WKUIDelegate {
    public let webView: WKWebView
    public let cookiePolicy: CookiePolicy
    let world = WKContentWorld.world(name: "superscraper")
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var lastError: Error?
    var runtimeInstalled = false
    var busy = false
    /// Views beyond `maxSize` created for user-initiated work; discarded on release.
    var isOverflow = false
    private var mediaBlockerApplied = false

    #if os(macOS)
    private var window: NSWindow?
    #endif

    public init(cookiePolicy: CookiePolicy, runtimeJS: String) {
        self.cookiePolicy = cookiePolicy
        Self.prepareMediaBlocker()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = cookiePolicy == .persistent ? .default() : .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        config.suppressesIncrementalRendering = true
        config.applicationNameForUserAgent = nil
        if #available(macOS 11.3, iOS 14.5, *) { config.upgradeKnownHostsToHTTPS = true }
        #if os(iOS)
        // Inline playback must stay *enabled*: with it off, any video a page manages to start is presented in the
        // system fullscreen player on top of the host app. The guard script below refuses playback anyway.
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        // The iOS equivalent of "Request Desktop Website": without it WebKit stays in mobile content mode even
        // though the UA string is overridden, and sites can still decide they're on a phone.
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        #endif
        // Runtime + guard scripts in our private content world, at document start.
        let guardScript = """
        (function(){ try {
          window.alert = function(){}; window.confirm = function(){ return false; }; window.prompt = function(){ return null; };
          window.print = function(){}; window.open = function(){ return null; };
          if (navigator.mediaDevices) { navigator.mediaDevices.getUserMedia = function(){ return Promise.reject(new Error('blocked')); }; }
          if (window.Notification) { try { Object.defineProperty(window, 'Notification', { value: undefined }); } catch(e){} }
          if (navigator.geolocation) { navigator.geolocation.getCurrentPosition = function(_, e){ e && e({code: 1}); }; navigator.geolocation.watchPosition = function(_, e){ e && e({code: 1}); return 0; }; }
          // Never play media: reject like a blocked autoplay would, so pages take their normal "autoplay blocked" path.
          if (window.HTMLMediaElement) {
            var proto = HTMLMediaElement.prototype;
            try { Object.defineProperty(proto, 'play', { configurable: true, writable: true, value: function(){ try { this.pause(); } catch(e){} return Promise.reject(new DOMException('Playback is not allowed in this context', 'NotAllowedError')); } }); } catch(e){}
            try { Object.defineProperty(proto, 'autoplay', { configurable: true, get: function(){ return false; }, set: function(){} }); } catch(e){}
          }
          document.addEventListener('DOMContentLoaded', function(){ document.querySelectorAll('video,audio').forEach(function(m){ m.muted = true; m.autoplay = false; try { m.pause(); } catch(e){} }); });
        } catch(e){} })();
        """
        config.userContentController.addUserScript(WKUserScript(source: guardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        if let blocker = Self.mediaBlocker { config.userContentController.add(blocker); mediaBlockerApplied = true }
        config.userContentController.addUserScript(WKUserScript(source: runtimeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        webView.customUserAgent = superscraperUserAgent
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if os(macOS)
        // Keep the view in an offscreen, never-shown window so layout/timers behave like a real page.
        let w = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = webView
        w.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window = w
        #else
        attachToWindowIfNeeded()
        #endif
    }

    /// Content rules that stop video/audio resources loading at all in headless views (nothing here ever plays them,
    /// and they are the heaviest thing on a page). Compiled once per process, asynchronously.
    static var mediaBlocker: WKContentRuleList?
    private static var mediaBlockerRequested = false
    static func prepareMediaBlocker() {
        if mediaBlockerRequested { return }
        mediaBlockerRequested = true
        let rules = """
        [{"trigger": {"url-filter": ".*", "resource-type": ["media"]}, "action": {"type": "block"}}]
        """
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "superscraper-media-block", encodedContentRuleList: rules) { list, _ in
            Task { @MainActor in mediaBlocker = list }
        }
    }
    func applyMediaBlockerIfNeeded() {
        guard let blocker = Self.mediaBlocker, !mediaBlockerApplied else { return }
        mediaBlockerApplied = true
        webView.configuration.userContentController.add(blocker)
    }
    #if os(iOS)
    /// WebKit treats a WKWebView that is not in any window as invisible: requestAnimationFrame stops and
    /// IntersectionObserver never fires, which breaks lazy-loading feeds (Reddit, Instagram, X). Park the view
    /// offscreen inside the app's window instead, mirroring the offscreen NSWindow trick on macOS.
    private func attachToWindowIfNeeded() {
        if webView.window != nil { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        guard let host = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return }
        webView.frame = CGRect(x: -10000, y: -10000, width: 1280, height: 900)
        webView.isUserInteractionEnabled = false
        webView.isAccessibilityElement = false
        webView.accessibilityElementsHidden = true
        host.insertSubview(webView, at: 0)
    }
    #endif

    // MARK: Loading

    public func load(_ url: URL, timeout: TimeInterval) async throws {
        applyMediaBlockerIfNeeded()
        #if os(iOS)
        attachToWindowIfNeeded() // the window may not have existed when the pool was created at launch
        #endif
        try await withTimeout(timeout, label: "load \(url)") { @MainActor [self] in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                    self.loadContinuation?.resume(throwing: SuperscraperError.cancelled)
                    self.loadContinuation = c
                    var req = URLRequest(url: url)
                    req.timeoutInterval = timeout
                    req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
                    req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
                    self.webView.load(req)
                }
            } onCancel: {
                Task { @MainActor in
                    self.webView.stopLoading()
                    self.loadContinuation?.resume(throwing: SuperscraperError.timeout("load \(url)"))
                    self.loadContinuation = nil
                }
            }
        }
    }

    /// Load a blank page (used for static extraction so DOMParser + runtime are available without loading the target natively).
    public func loadBlank() async throws {
        if webView.url?.absoluteString == "about:blank", runtimeInstalled { return }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.loadContinuation?.resume(throwing: SuperscraperError.cancelled)
            self.loadContinuation = c
            webView.loadHTMLString("<!doctype html><html><head><meta charset=utf-8><title>superscraper</title></head><body></body></html>", baseURL: URL(string: "about:blank"))
        }
        runtimeInstalled = true
    }

    public func stop() {
        webView.stopLoading()
        loadContinuation?.resume(throwing: SuperscraperError.cancelled)
        loadContinuation = nil
    }

    // MARK: JS

    /// Evaluate an async function body in the superscraper content world.
    private var pendingCalls: [Int: CheckedContinuation<Any?, Error>] = [:]
    private var nextCallId = 0

    public func callAsync(_ body: String, arguments: [String: Any] = [:], timeout: TimeInterval) async throws -> Any? {
        nextCallId += 1
        let id = nextCallId
        return try await withTimeout(timeout, label: "js") { @MainActor [self] in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<Any?, Error>) in
                    self.pendingCalls[id] = c
                    self.webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: self.world) { result in
                        guard let c = self.pendingCalls.removeValue(forKey: id) else { return } // already timed out
                        switch result {
                        case .success(let v): c.resume(returning: v)
                        case .failure(let e): c.resume(throwing: SuperscraperError.js(Self.describe(e)))
                        }
                    }
                }
            } onCancel: {
                Task { @MainActor in
                    if let c = self.pendingCalls.removeValue(forKey: id) { c.resume(throwing: SuperscraperError.timeout("js")) }
                }
            }
        }
    }

    /// Abandon every in-flight call and load (used when a view is released or its process dies).
    func failPending(_ error: Error) {
        let calls = pendingCalls; pendingCalls = [:]
        calls.values.forEach { $0.resume(throwing: error) }
        loadContinuation?.resume(throwing: error); loadContinuation = nil
    }

    static func describe(_ e: Error) -> String {
        let ns = e as NSError
        if let msg = ns.userInfo["WKJavaScriptExceptionMessage"] as? String {
            let line = ns.userInfo["WKJavaScriptExceptionLineNumber"] ?? ""
            return "\(msg) (line \(line))"
        }
        return ns.localizedDescription
    }

    // MARK: WKNavigationDelegate

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume(); loadContinuation = nil
    }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { loadContinuation?.resume(); loadContinuation = nil; return }
        loadContinuation?.resume(throwing: SuperscraperError.network(error.localizedDescription)); loadContinuation = nil
    }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        loadContinuation?.resume(throwing: SuperscraperError.network(error.localizedDescription)); loadContinuation = nil
    }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        runtimeInstalled = false
        failPending(SuperscraperError.network("web content process terminated"))
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Block non-http(s) schemes (app links, mailto, etc.).
        if let s = navigationAction.request.url?.scheme?.lowercased(), !["http", "https", "about", "blank"].contains(s) { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    // MARK: WKUIDelegate — swallow everything

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) { completionHandler() }
    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) { completionHandler(false) }
    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) { completionHandler(nil) }
    @available(macOS 12.0, iOS 15.0, *)
    public func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    #if os(macOS)
    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) { completionHandler(nil) }
    #endif
}

/// A small pool of headless webviews. On-device one is usually enough; the CLI uses a few for parallel work.
///
/// Three lanes: background page-loading views (`lease(policy:)`, bounded by `maxSize`, resizable at runtime), a
/// reserved page-loading view for `.userInitiated` work (something the user is looking at right now; never used by
/// background leases, and a temporary overflow view is created if it is already busy), and a reusable blank view
/// for static extraction (`leaseStatic()`), so parsing HTML you already fetched never waits behind a live page load.
/// Waiters are served by priority.
@MainActor
public final class WebViewPool {
    private var views: [HeadlessWebView] = []
    private struct Waiter { let priority: FetchPriority; let seq: Int; let continuation: CheckedContinuation<Void, Never> }
    private var waiters: [Waiter] = []
    private var waiterSeq = 0
    private var staticViews: [HeadlessWebView] = []
    private var staticWaiters: [Waiter] = []
    /// Background/normal page-loading views. Can be changed at runtime; extra views drain as they are released.
    public var maxSize: Int { didSet { maxSize = max(1, maxSize); resumeNext(lane: .page) } }
    public let maxStatic: Int
    /// The reserved user-initiated view (persistent cookies), created on first use.
    private var userView: HeadlessWebView?
    let runtimeJS: String

    public init(maxSize: Int = 1, maxStatic: Int = 1, runtimeJS: String) {
        self.maxSize = max(1, maxSize)
        self.maxStatic = max(1, maxStatic)
        self.runtimeJS = runtimeJS
    }

    /// Lease a page-loading webview with the given cookie policy. Ephemeral views are created fresh and discarded on release.
    public func lease(policy: CookiePolicy, priority: FetchPriority = .normal) async -> HeadlessWebView {
        if priority == .userInitiated {
            // Dedicated lane: the reserved view if it's free (persistent cookies only), else a temporary view.
            if policy == .persistent {
                if let v = userView, !v.busy { v.busy = true; return v }
                if userView == nil { let v = HeadlessWebView(cookiePolicy: .persistent, runtimeJS: runtimeJS); v.busy = true; userView = v; return v }
            }
            let v = HeadlessWebView(cookiePolicy: policy, runtimeJS: runtimeJS); v.busy = true; v.isOverflow = true; views.append(v); return v
        }
        while true {
            if policy == .persistent, let v = views.first(where: { !$0.busy && $0.cookiePolicy == .persistent && !$0.isOverflow }) { v.busy = true; return v }
            let persistentCount = views.filter { $0.cookiePolicy == .persistent && !$0.isOverflow }.count
            let busyCount = views.filter { $0.busy && !$0.isOverflow }.count
            if busyCount < maxSize {
                if policy == .ephemeral {
                    let v = HeadlessWebView(cookiePolicy: .ephemeral, runtimeJS: runtimeJS); v.busy = true; views.append(v); return v
                } else if persistentCount < maxSize {
                    let v = HeadlessWebView(cookiePolicy: .persistent, runtimeJS: runtimeJS); v.busy = true; views.append(v); return v
                }
            }
            await wait(lane: .page, priority: priority)
        }
    }

    public func release(_ view: HeadlessWebView) {
        view.stop()
        view.failPending(SuperscraperError.cancelled)
        view.busy = false
        if staticViews.contains(where: { $0 === view }) { resumeNext(lane: .static); return }
        if view === userView { view.webView.loadHTMLString("", baseURL: nil); view.runtimeInstalled = false; return }
        let persistentCount = views.filter { $0.cookiePolicy == .persistent && !$0.isOverflow }.count
        if view.cookiePolicy == .ephemeral || view.isOverflow || persistentCount > maxSize { views.removeAll { $0 === view } }
        else { view.webView.loadHTMLString("", baseURL: nil); view.runtimeInstalled = false }
        resumeNext(lane: .page)
    }

    /// Lease a blank view for static extraction (DOMParser + runtime, never navigates to the target). Reused across
    /// calls, so there is no web-process spin-up or blank-page load per extraction after the first.
    public func leaseStatic(priority: FetchPriority = .normal) async -> HeadlessWebView {
        while true {
            if let v = staticViews.first(where: { !$0.busy }) { v.busy = true; return v }
            if staticViews.count < maxStatic {
                let v = HeadlessWebView(cookiePolicy: .ephemeral, runtimeJS: runtimeJS); v.busy = true; staticViews.append(v); return v
            }
            await wait(lane: .static, priority: priority)
        }
    }

    private enum Lane { case page, `static` }

    private func wait(lane: Lane, priority: FetchPriority) async {
        waiterSeq += 1
        let seq = waiterSeq
        await withCheckedContinuation { c in
            let w = Waiter(priority: priority, seq: seq, continuation: c)
            switch lane { case .page: waiters.append(w); case .static: staticWaiters.append(w) }
        }
    }

    /// Wake the highest-priority (then oldest) waiter; it re-checks availability in its lease loop.
    private func resumeNext(lane: Lane) {
        let queue = lane == .page ? waiters : staticWaiters
        guard let best = queue.max(by: { ($0.priority, -$0.seq) < ($1.priority, -$1.seq) }) else { return }
        switch lane { case .page: waiters.removeAll { $0.seq == best.seq }; case .static: staticWaiters.removeAll { $0.seq == best.seq } }
        best.continuation.resume()
    }
}

// MARK: - Timeout helper

/// Runs `op` with a deadline. `op` must respond to task cancellation (the webview helpers above do) — a task group
/// waits for its children, so a non-cancellable child would defeat the timeout.
func withTimeout<T>(_ seconds: TimeInterval, label: String, _ op: @escaping @Sendable () async throws -> T) async throws -> T where T: Sendable {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await op() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            throw SuperscraperError.timeout(label)
        }
        do {
            let r = try await group.next()!
            group.cancelAll()
            return r
        } catch {
            group.cancelAll()
            throw error
        }
    }
}
