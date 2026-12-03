import XCTest
@testable import LocalAgent

final class LocalWebWidgetTests: LocalAgentTestCase {
    private let page = "<!doctype html><html><head><title>cube</title></head><body><script type=\"module\">import * as THREE from \"https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js\";</script></body></html>"

    private func folder() -> URL {
        return AIAssistantTestStorage.configure(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("web-widget-\(UUID().uuidString)", isDirectory: true))
    }

    func testAWebWidgetIsStoredBesideTheChatAndSurvivesAReload() throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let widget = try XCTUnwrap(AIAssistantRecord.Widget(["html": "<p>fallback</p>", "web": page, "width": 420, "height": 0]))
        XCTAssertTrue(widget.isWeb)
        XCTAssertEqual(widget.pendingWeb, page)
        XCTAssertEqual(widget.height, LocalWebWidget.defaultHeight)
        let history = AIAssistantHistory(directory: directory)
        let record = history.append(outgoing: false, text: "", widget: widget)
        let stored = try XCTUnwrap(record.widget)
        XCTAssertNil(stored.pendingWeb, "the page goes to a file, not into the history JSON")
        let name = try XCTUnwrap(stored.web)
        XCTAssertTrue(name.hasPrefix("web-") && name.hasSuffix(".html"))
        let reloaded = AIAssistantHistory(directory: directory)
        let again = try XCTUnwrap(reloaded.records.first?.widget)
        XCTAssertEqual(again.web, name)
        XCTAssertTrue(again.isWeb)
        XCTAssertEqual(again.html, "<p>fallback</p>")
        XCTAssertEqual(reloaded.webPage(again), page)
        reloaded.remove(ids: [record.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path), "removing the record removes its page")
    }

    func testASandboxWidgetStaysASandboxWidget() throws {
        let widget = try XCTUnwrap(AIAssistantRecord.Widget(["html": "<p>hi</p>", "width": 300, "height": 200, "name": "clock"]))
        XCTAssertFalse(widget.isWeb)
        XCTAssertEqual(widget.name, "clock")
        XCTAssertEqual(widget.height, 200)
        XCTAssertNil(AIAssistantRecord.Widget(["html": "<p>hi</p>", "web": String(repeating: "a", count: LocalWebWidget.maxBytes + 1)])?.pendingWeb, "an oversized page is dropped")
        XCTAssertNil(AIAssistantHistory(directory: folder(), persistent: false).webPage(AIAssistantRecord.Widget(html: "x", width: 0, height: 0)))
    }

    func testOnlyTheThreeCDNsAndInlineDataLoad() throws {
        let allowed = ["https://cdnjs.cloudflare.com/ajax/libs/three.js/0.160.0/three.min.js", "https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js", "https://unpkg.com/three@0.160.0/build/three.module.js", "data:image/png;base64,AAAA", "blob:null/1234", "about:blank"]
        for value in allowed {
            XCTAssertTrue(LocalWebWidget.allowsLoad(try XCTUnwrap(URL(string: value))), value)
        }
        let blocked = ["http://cdnjs.cloudflare.com/ajax/libs/x/1/x.js", "https://cdn.jsdelivr.net/gh/user/repo@1/x.js", "https://evil.example/x.js", "https://cdnjs.cloudflare.com.evil.example/x.js", "file:///etc/passwd", "wss://unpkg.com/socket", "tg://resolve?domain=x"]
        for value in blocked {
            XCTAssertFalse(LocalWebWidget.allowsLoad(try XCTUnwrap(URL(string: value))), value)
        }
    }

    func testTheContentRulesBlockEverythingButTheCDNs() throws {
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(LocalWebWidget.contentRules.utf8)) as? [[String: [String: String]]])
        XCTAssertEqual(rules.first?["trigger"]?["url-filter"], ".*")
        XCTAssertEqual(rules.first?["action"]?["type"], "block")
        let exceptions = rules.dropFirst().compactMap { $0["action"]?["type"] == "ignore-previous-rules" ? $0["trigger"]?["url-filter"] : nil }
        XCTAssertEqual(exceptions.count, rules.count - 1)
        XCTAssertTrue(exceptions.contains("^https://cdn\\.jsdelivr\\.net/npm/"))
        XCTAssertTrue(exceptions.contains("^https://cdnjs\\.cloudflare\\.com/"))
        XCTAssertTrue(exceptions.contains("^https://unpkg\\.com/"))
        XCTAssertTrue(exceptions.contains("^data:"))
        XCTAssertFalse(exceptions.contains { $0.contains("http:") })
    }

    func testThePolicyHasNoNetworkBeyondScripts() {
        let policy = LocalWebWidget.contentSecurityPolicy
        XCTAssertTrue(policy.contains("connect-src 'none'"))
        XCTAssertTrue(policy.contains("default-src 'none'"))
        XCTAssertTrue(policy.contains("frame-src 'none'"))
        XCTAssertFalse(policy.contains("unsafe-eval"))
        for host in LocalWebWidget.hosts {
            XCTAssertTrue(policy.contains("https://\(host)"))
        }
        let injected = LocalWebWidget.page(page)
        let meta = injected.range(of: "Content-Security-Policy")
        let script = injected.range(of: "<script")
        XCTAssertNotNil(meta)
        XCTAssertLessThan(try! XCTUnwrap(meta).lowerBound, try! XCTUnwrap(script).lowerBound, "the policy comes before any script")
        XCTAssertTrue(LocalWebWidget.page("<canvas></canvas>").hasPrefix("<head><meta http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(LocalWebWidget.page("<html lang=\"en\"><body></body></html>").contains("<html lang=\"en\"><head><meta"))
    }

    func testOnlyTheFirstLoadNavigates() {
        XCTAssertTrue(LocalWebWidget.allowsNavigation(URL(string: "about:blank"), initial: true))
        XCTAssertTrue(LocalWebWidget.allowsNavigation(nil, initial: true))
        XCTAssertFalse(LocalWebWidget.allowsNavigation(URL(string: "https://unpkg.com/"), initial: true))
        XCTAssertFalse(LocalWebWidget.allowsNavigation(URL(string: "about:blank"), initial: false))
    }

    func testAtMostThreeWidgetsStayLive() {
        let pool = LocalWebWidgetPool<Int>()
        XCTAssertEqual(pool.activate(1), [])
        XCTAssertEqual(pool.activate(2), [])
        XCTAssertEqual(pool.activate(3), [])
        XCTAssertEqual(pool.activate(1), [], "showing a live one again only refreshes it")
        XCTAssertEqual(pool.activate(4), [2], "the least recently shown one goes")
        XCTAssertEqual(pool.live, [3, 1, 4])
        pool.release(1)
        XCTAssertFalse(pool.isLive(1))
        XCTAssertEqual(pool.activate(5), [])
        XCTAssertEqual(LocalWebWidgetPool<Int>(limit: 0).limit, 1)
    }

    func testWebWidgetsCantBeSentAndTheirHeightIsClamped() throws {
        var web = AIAssistantRecord.Widget(html: "x", width: 0, height: 0)
        web.web = "web-1.html"
        let plain = AIAssistantRecord(id: 1, outgoing: false, text: "hi", date: 1)
        let widget = AIAssistantRecord(id: 2, outgoing: false, text: "", date: 2, widget: web)
        XCTAssertFalse(LocalWebWidget.blocksSending([plain]))
        XCTAssertTrue(LocalWebWidget.blocksSending([plain, widget]))
        XCTAssertEqual(LocalWebWidget.height(10), LocalWebWidget.minHeight)
        XCTAssertEqual(LocalWebWidget.height(500), 500)
        XCTAssertEqual(LocalWebWidget.height(99_999), LocalWebWidget.maxHeight)
    }
}
