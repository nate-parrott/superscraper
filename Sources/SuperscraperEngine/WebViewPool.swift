import Foundation
import WebKit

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

    #if os(macOS)
    private var window: NSWindow?
    #endif

    public init(cookiePolicy: CookiePolicy, runtimeJS: String) {
        self.cookiePolicy = cookiePolicy
        let config = WKWebViewConfiguration()
        config.websiteDataStore = cookiePolicy == .persistent ? .default() : .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.suppressesIncrementalRendering = true
        config.applicationNameForUserAgent = nil
        if #available(macOS 11.3, iOS 14.5, *) { config.upgradeKnownHostsToHTTPS = true }
        #if os(iOS)
        config.allowsInlineMediaPlayback = false
        #endif
        // Runtime + guard scripts in our private content world, at document start.
        let guardScript = """
        (function(){ try {
          window.alert = function(){}; window.confirm = function(){ return false; }; window.prompt = function(){ return null; };
          window.print = function(){}; window.open = function(){ return null; };
          if (navigator.mediaDevices) { navigator.mediaDevices.getUserMedia = function(){ return Promise.reject(new Error('blocked')); }; }
          if (window.Notification) { try { Object.defineProperty(window, 'Notification', { value: undefined }); } catch(e){} }
          if (navigator.geolocation) { navigator.geolocation.getCurrentPosition = function(_, e){ e && e({code: 1}); }; navigator.geolocation.watchPosition = function(_, e){ e && e({code: 1}); return 0; }; }
          document.addEventListener('DOMContentLoaded', function(){ document.querySelectorAll('video,audio').forEach(function(m){ m.muted = true; m.autoplay = false; }); });
        } catch(e){} })();
        """
        config.userContentController.addUserScript(WKUserScript(source: guardScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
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
        #endif
    }

    // MARK: Loading

    public func load(_ url: URL, timeout: TimeInterval) async throws {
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
@MainActor
public final class WebViewPool {
    private var views: [HeadlessWebView] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    public let maxSize: Int
    let runtimeJS: String

    public init(maxSize: Int = 1, runtimeJS: String) {
        self.maxSize = max(1, maxSize)
        self.runtimeJS = runtimeJS
    }

    /// Lease a webview with the given cookie policy. Ephemeral views are created fresh and discarded on release.
    public func lease(policy: CookiePolicy) async -> HeadlessWebView {
        while true {
            if policy == .persistent, let v = views.first(where: { !$0.busy && $0.cookiePolicy == .persistent }) { v.busy = true; return v }
            let persistentCount = views.filter { $0.cookiePolicy == .persistent }.count
            let busyCount = views.filter { $0.busy }.count
            if busyCount < maxSize {
                if policy == .ephemeral {
                    let v = HeadlessWebView(cookiePolicy: .ephemeral, runtimeJS: runtimeJS); v.busy = true; views.append(v); return v
                } else if persistentCount < maxSize {
                    let v = HeadlessWebView(cookiePolicy: .persistent, runtimeJS: runtimeJS); v.busy = true; views.append(v); return v
                }
            }
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    public func release(_ view: HeadlessWebView) {
        view.stop()
        view.failPending(SuperscraperError.cancelled)
        view.busy = false
        if view.cookiePolicy == .ephemeral { views.removeAll { $0 === view } }
        else { view.webView.loadHTMLString("", baseURL: nil); view.runtimeInstalled = false }
        let w = waiters; waiters = []
        w.forEach { $0.resume() }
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
