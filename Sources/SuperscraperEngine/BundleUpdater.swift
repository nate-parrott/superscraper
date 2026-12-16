import Foundation
import ZIPFoundation

/// Downloads the rules bundle (a zip of the Rules/ directory) from a static URL with ETag support,
/// at most once per `minInterval` (daily by default), and extracts it into `cacheDirectory/rules`.
public final class BundleUpdater: @unchecked Sendable {
    public let bundleURL: URL
    public let cacheDirectory: URL
    public var minInterval: TimeInterval = 24 * 3600
    private let stateURL: URL
    /// Host transport for the bundle download (set by the engine when its options carry one).
    public var transport: (any SuperscraperTransport)?

    public struct State: Codable { public var etag: String?; public var lastCheck: Date?; public var lastUpdate: Date? }

    /// Default location: latest GitHub release asset of the public repo.
    public static let defaultBundleURL = URL(string: "https://github.com/nate-parrott/superscraper/releases/latest/download/superscraper-rules.zip")!

    public init(bundleURL: URL = BundleUpdater.defaultBundleURL, cacheDirectory: URL) {
        self.bundleURL = bundleURL
        self.cacheDirectory = cacheDirectory
        self.stateURL = cacheDirectory.appendingPathComponent("bundle-state.json")
    }

    public var rulesDirectory: URL { cacheDirectory.appendingPathComponent("rules") }
    public var hasRules: Bool { FileManager.default.fileExists(atPath: rulesDirectory.appendingPathComponent("anyarticle.json").path) }

    public func state() -> State {
        (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
    }
    private func save(_ s: State) { try? JSONEncoder().encode(s).write(to: stateURL, options: .atomic) }

    /// Returns true if rules were updated.
    @discardableResult
    public func updateIfNeeded(force: Bool = false) async throws -> Bool {
        var s = state()
        if !force, hasRules, let last = s.lastCheck, Date().timeIntervalSince(last) < minInterval { return false }
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var req = URLRequest(url: bundleURL)
        req.setValue(superscraperUserAgent, forHTTPHeaderField: "User-Agent")
        if hasRules, let etag = s.etag { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp): (Data, URLResponse)
        if let transport { (data, resp) = try await transport.fetch(req, priority: .background) } else { (data, resp) = try await URLSession.shared.data(for: req) }
        let http = resp as? HTTPURLResponse
        s.lastCheck = Date()
        if http?.statusCode == 304 { save(s); return false }
        guard let code = http?.statusCode, (200..<300).contains(code) else { save(s); throw SuperscraperError.http(http?.statusCode ?? -1, bundleURL) }
        try install(zipData: data)
        s.etag = http?.value(forHTTPHeaderField: "ETag")
        s.lastUpdate = Date()
        save(s)
        return true
    }

    /// Extract a bundle zip into place (atomically swaps the rules directory).
    public func install(zipData: Data) throws {
        let fm = FileManager.default
        let tmpZip = cacheDirectory.appendingPathComponent("bundle-\(UUID().uuidString).zip")
        let tmpDir = cacheDirectory.appendingPathComponent("rules-\(UUID().uuidString)")
        try data(zipData, writeTo: tmpZip)
        defer { try? fm.removeItem(at: tmpZip); try? fm.removeItem(at: tmpDir) }
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        try fm.unzipItem(at: tmpZip, to: tmpDir)
        // The zip may contain a single top-level folder; flatten it.
        var root = tmpDir
        let entries = try fm.contentsOfDirectory(atPath: tmpDir.path).filter { !$0.hasPrefix(".") }
        if entries.count == 1, entries[0] != "anyarticle.json" {
            let sub = tmpDir.appendingPathComponent(entries[0])
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue { root = sub }
        }
        guard fm.fileExists(atPath: root.appendingPathComponent("anyarticle.json").path) else { throw SuperscraperError.invalidRule("bundle missing anyarticle.json") }
        let old = cacheDirectory.appendingPathComponent("rules-old")
        try? fm.removeItem(at: old)
        if fm.fileExists(atPath: rulesDirectory.path) { try fm.moveItem(at: rulesDirectory, to: old) }
        try fm.moveItem(at: root, to: rulesDirectory)
        try? fm.removeItem(at: old)
    }

    private func data(_ d: Data, writeTo url: URL) throws { try d.write(to: url, options: .atomic) }
}
