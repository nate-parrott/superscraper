import XCTest
@testable import SuperscraperEngine

final class EngineTests: XCTestCase {
    func testCandidateFiles() {
        XCTAssertEqual(RuleStore.candidateFiles(for: "www.nytimes.com"), ["www__nytimes__com.json", "nytimes__com.json", "__nytimes__com.json"])
        XCTAssertEqual(RuleStore.candidateFiles(for: "foo.tumblr.com"), ["foo__tumblr__com.json", "__foo__tumblr__com.json", "__tumblr__com.json"])
    }

    @MainActor
    func testExtractorForms() async throws {
        let engine = SuperscraperEngine(rulesDirectory: URL(fileURLWithPath: "/tmp"))
        let u = URL(string: "https://example.com/")!
        func run(_ src: String) async -> ScrapeResult {
            let rule = Rule(urlRegex: ".", target: .article, extractMode: .staticHTML, staticExtractor: src)
            return await engine.scrape(url: u, html: "<p>x</p>", using: LoadedRule(rule: rule, source: "t"))
        }
        // function body
        let r_3942 = await run("return SS.success([SS.article({title: 't', markdown: 'm'})])"); XCTAssertTrue(r_3942.isSuccess, "\(r_3942.outcome)")
        // expression
        let r_1976 = await run("SS.success([SS.article({title: 't', markdown: 'm'})])"); XCTAssertTrue(r_1976.isSuccess, "\(r_1976.outcome)")
        // arrow function expression
        let r_4229 = await run("({dom}) => SS.success([SS.article({title: dom.body.textContent, markdown: 'm'})])"); XCTAssertTrue(r_4229.isSuccess, "\(r_4229.outcome)")
        // helper declarations before the body
        let r_4301 = await run("function helper() { return 'm'; }\nreturn SS.success([SS.article({title: 't', markdown: helper()})]);"); XCTAssertTrue(r_4301.isSuccess, "\(r_4301.outcome)")
        // syntax error is reported, not thrown
        let bad = await run("return SS.success(["); if case .failure(let why) = bad.outcome { XCTAssertTrue(why.contains("compile") || why.contains("threw"), why) } else { XCTFail("expected failure") }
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
