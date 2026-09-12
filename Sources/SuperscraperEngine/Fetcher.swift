import Foundation

public struct FetchResponse: Sendable {
    public var data: Data
    public var text: String
    public var finalURL: URL
    public var statusCode: Int
    public var contentType: String?
}

/// Plain HTTP fetching with the shared cookie jar (so a persisted sign-in helps static fetches too).
public final class Fetcher: @unchecked Sendable {
    let session: URLSession
    public init(timeout: TimeInterval = 20) {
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

    public func fetch(_ url: URL, headers: [String: String] = [:], accept: String? = nil) async throws -> FetchResponse {
        var req = URLRequest(url: url)
        req.setValue(accept ?? "text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.8,*/*;q=0.7", forHTTPHeaderField: "Accept")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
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
