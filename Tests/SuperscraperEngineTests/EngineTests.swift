import XCTest
@testable import SuperscraperEngine

final class EngineTests: XCTestCase {
    func testCandidateFiles() {
        XCTAssertEqual(RuleStore.candidateFiles(for: "www.nytimes.com"), ["www__nytimes__com.json", "nytimes__com.json", "__nytimes__com.json"])
        XCTAssertEqual(RuleStore.candidateFiles(for: "foo.tumblr.com"), ["foo__tumblr__com.json", "__foo__tumblr__com.json", "__tumblr__com.json"])
    }

    func testWrapExtractor() {
        XCTAssertTrue(SuperscraperEngine.wrapExtractor("return SS.success([])").contains("const {dom, url, html} = __ctx;\nreturn SS.success([])"))
        XCTAssertTrue(SuperscraperEngine.wrapExtractor("({dom}) => SS.success([])").contains("const __fn = ("))
        XCTAssertTrue(SuperscraperEngine.wrapExtractor("SS.success([])").contains("return (\nSS.success([])"))
    }

    @MainActor
    func testMarkdownConversion() async throws {
        let engine = SuperscraperEngine(rulesDirectory: URL(fileURLWithPath: "/tmp"))
        let html = "<html><body><h1>Title</h1><p>Hello <b>world</b> and <a href='/x'>link</a>.</p><ul><li>one</li><li>two<ul><li>nested</li></ul></li></ul><pre><code class='language-js'>let x = 1;</code></pre><blockquote><p>quote</p></blockquote></body></html>"
        let out = try await engine.runStaticJS(url: URL(string: "https://example.com/a")!, html: html, body: "return SS.toMarkdown(dom.body, {baseUrl: url})")
        let md = out as? String ?? ""
        XCTAssertTrue(md.contains("## Title"), md)
        XCTAssertTrue(md.contains("Hello **world** and [link](https://example.com/x)."), md)
        XCTAssertTrue(md.contains("- one\n- two\n  - nested"), md)
        XCTAssertTrue(md.contains("```js\nlet x = 1;\n```"), md)
        XCTAssertTrue(md.contains("> quote"), md)
    }

    @MainActor
    func testFeedParsing() async throws {
        let engine = SuperscraperEngine(rulesDirectory: URL(fileURLWithPath: "/tmp"))
        let rss = """
        <?xml version="1.0"?><rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Feed</title><link>https://example.com</link>
        <item><title>Post One - Feed</title><link>https://example.com/1</link><guid>1</guid><pubDate>Mon, 01 Jan 2024 00:00:00 GMT</pubDate><content:encoded><![CDATA[<p>Body <em>text</em></p><img src="/i.jpg">]]></content:encoded></item>
        </channel></rss>
        """
        // Pass the feed through `html` so no JS escaping is needed.
        let out = try await engine.runStaticJS(url: URL(string: "https://example.com")!, html: rss, body: "const f = SS.parseFeed(html, url); return SS.feedToListing(f, {isFullText: true, siteNames: ['Feed']})")
        let s = out as? String ?? ""
        let data = try XCTUnwrap(s.data(using: .utf8))
        let listing = try JSONDecoder().decode(ArticleListing.self, from: data)
        XCTAssertEqual(listing.items.count, 1)
        XCTAssertEqual(listing.items[0].mainText, "Post One")
        XCTAssertEqual(listing.items[0].fullArticleContent?.markdown, "Body *text*")
        XCTAssertEqual(listing.items[0].fullArticleContent?.heroImage, "https://example.com/i.jpg")
    }
}
