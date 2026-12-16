import Foundation

public struct FetchResponse: Sendable {
    public var data: Data
    public var text: String
    public var finalURL: URL
    public var statusCode: Int
    public var contentType: String?
}

/// Relative urgency of a scrape. Drives webview lease order (user-initiated work jumps the queue and may spin up a
/// temporary webview instead of waiting) and is handed to the host's transport so it can prioritize the HTTP side.
public enum FetchPriority: Int, Comparable, Sendable {
    case background = 0
    case normal = 1
    case userInitiated = 2
    public static func < (a: FetchPriority, b: FetchPriority) -> Bool { a.rawValue < b.rawValue }
}

/// Host-provided HTTP transport (e.g. an app's request queue/cache). Requests arrive with the engine's user agent and
/// headers already set; cookies should come from the shared jar so a persisted sign-in applies.
public protocol SuperscraperTransport: Sendable {
    func fetch(_ request: URLRequest, priority: FetchPriority) async throws -> (Data, URLResponse)
}

/// Plain HTTP fetching with the shared cookie jar (so a persisted sign-in helps static fetches too).
/// When a `transport` is set, requests go through it instead of the built-in URLSession.
public final class Fetcher: @unchecked Sendable {
    let session: URLSession
    let transport: (any SuperscraperTransport)?
    public init(timeout: TimeInterval = 20, transport: (any SuperscraperTransport)? = nil) {
        self.transport = transport
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout * 2
        c.httpCookieStorage = .shared
        c.httpAdditionalHeaders = [
            "User-Agent": superscraperUserAgent,
            "Accept-Language": "en-US,en;q=0.9",
        ]
        session = URLSession(configuration: c)
    }

    public func fetch(_ url: URL, headers: [String: String] = [:], accept: String? = nil, priority: FetchPriority = .normal) async throws -> FetchResponse {
        var req = URLRequest(url: url)
        req.timeoutInterval = session.configuration.timeoutIntervalForRequest
        req.setValue(accept ?? "text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.8,*/*;q=0.7", forHTTPHeaderField: "Accept")
        if transport != nil {
            req.setValue(superscraperUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp): (Data, URLResponse)
        if let transport { (data, resp) = try await transport.fetch(req, priority: priority) } else { (data, resp) = try await session.data(for: req) }
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 200
        let ct = http?.value(forHTTPHeaderField: "Content-Type")
        if code >= 400 { throw SuperscraperError.http(code, url) }
        return FetchResponse(data: data, text: Self.decode(data, contentType: ct), finalURL: resp.url ?? url, statusCode: code, contentType: ct)
    }

    static func decode(_ data: Data, contentType: String?) -> String {
        if let ct = contentType?.lowercased(), let r = ct.range(of: "charset=") {
            let cs = ct[r.upperBound...].split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "") } ?? ""
            let enc = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if enc != kCFStringEncodingInvalidId, let s = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(enc))) { return s }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        // Sniff <meta charset> in the head.
        if let head = String(data: data.prefix(4096), encoding: .isoLatin1), let m = head.range(of: "charset=", options: .caseInsensitive) {
            var cs = String(head[m.upperBound...].prefix(30)); cs = cs.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            cs = String(cs.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            let enc = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if enc != kCFStringEncodingInvalidId, let s = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(enc))) { return s }
        }
        return String(decoding: data, as: UTF8.self)
    }
}
