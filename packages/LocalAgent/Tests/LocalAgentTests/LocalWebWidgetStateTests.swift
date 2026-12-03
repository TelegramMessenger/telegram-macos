import XCTest
import WebKit
@testable import LocalAgent

final class LocalWebWidgetStateTests: LocalAgentTestCase {
    private func directory() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("web-state-\(UUID().uuidString)", isDirectory: true)
        AIAssistantTestStorage.configure(url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private let page = "web-0f4c9a1e-1111-2222-3333-444455556666.html"

    func testTheStateFileSitsNextToThePage() {
        XCTAssertEqual(LocalWebWidgetState.fileName(forPage: page), "web-0f4c9a1e-1111-2222-3333-444455556666.state.json")
        XCTAssertNil(LocalWebWidgetState.fileName(forPage: "../web-x.html"))
        XCTAssertNil(LocalWebWidgetState.fileName(forPage: "history.json"))
    }

    func testOpsAreValidatedAndCapped() {
        var result = LocalWebWidgetState.apply([["op": "set", "key": "level", "value": "3"], ["op": "set", "key": "best", "value": "120"]], to: [:])
        XCTAssertEqual(result.state, ["level": "3", "best": "120"])
        XCTAssertEqual(result.rejected, 0)
        result = LocalWebWidgetState.apply([["op": "remove", "key": "level"], ["op": "set", "key": "n", "value": 5], ["op": "drop"], "junk", ["op": "set", "key": "big", "value": String(repeating: "x", count: LocalWebWidgetState.maxValueBytes + 1)]], to: result.state)
        XCTAssertEqual(result.state, ["best": "120"], "numbers, unknown ops, junk and oversized values are refused")
        XCTAssertEqual(result.rejected, 4)
        XCTAssertEqual(LocalWebWidgetState.apply("nope", to: ["a": "b"]).state, ["a": "b"])
        XCTAssertEqual(LocalWebWidgetState.apply([["op": "clear"]], to: ["a": "b"]).state, [:])
        var full: [String: String] = [:]
        let chunk = String(repeating: "y", count: LocalWebWidgetState.maxValueBytes - 8)
        var index = 0
        while true {
            let next = LocalWebWidgetState.apply([["op": "set", "key": "k\(index)", "value": chunk]], to: full)
            if next.applied == 0 {
                break
            }
            full = next.state
            index += 1
        }
        XCTAssertLessThanOrEqual(LocalWebWidgetState.bytes(full), LocalWebWidgetState.maxBytes)
        XCTAssertEqual(index, LocalWebWidgetState.maxBytes / (chunk.utf8.count + 2))
        XCTAssertEqual(LocalWebWidgetState.apply([["op": "set", "key": "k0", "value": "small"]], to: full).applied, 1, "replacing a value counts the old one out first")
    }

    func testTheStoreSavesAfterADebounceAndFlushesAndDeletes() throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(try XCTUnwrap(LocalWebWidgetState.fileName(forPage: page)))
        let store = LocalWebWidgetStateStore(directory: folder, delay: 0.2)
        XCTAssertTrue(store.apply([["op": "set", "key": "level", "value": "4"]], forPage: page))
        XCTAssertEqual(store.state(forPage: page), ["level": "4"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "writes wait for the debounce")
        store.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(LocalWebWidgetStateStore(directory: folder).state(forPage: page), ["level": "4"], "a new store reads it back")
        store.apply([["op": "set", "key": "best", "value": "9"]], forPage: page)
        let written = expectation(description: "debounced write")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            written.fulfill()
        }
        wait(for: [written], timeout: 2)
        XCTAssertEqual(LocalWebWidgetStateStore(directory: folder).state(forPage: page), ["level": "4", "best": "9"])
        store.remove(page: page)
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.state(forPage: page), [:])
        XCTAssertFalse(store.apply([["op": "set", "key": "a", "value": "b"]], forPage: "../escape.html"))
    }

    func testNewWritesUseTheFlatFormatAndLegacyJSONIsRewritten() throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(try XCTUnwrap(LocalWebWidgetState.fileName(forPage: page)))
        try AIAssistantEncryptedStorage.write(Data(#"{"level":"7","skip":3}"#.utf8), to: file)
        let store = LocalWebWidgetStateStore(directory: folder, delay: 0.05)
        XCTAssertEqual(store.state(forPage: page), ["level": "7"])
        store.flush()
        let rewritten = try AIAssistantEncryptedStorage.read(from: file)
        XCTAssertNotEqual(rewritten.first, UInt8(ascii: "{"))
        let decoded = try XCTUnwrap(LocalWebWidgetState.decode(rewritten))
        XCTAssertFalse(decoded.legacy)
        XCTAssertEqual(decoded.values as? [String: String], ["level": "7"])
        XCTAssertEqual(LocalWebWidgetStateStore(directory: folder).state(forPage: page), ["level": "7"])
        XCTAssertTrue(store.apply([["op": "set", "key": "best", "value": "12"]], forPage: page))
        store.flush()
        XCTAssertEqual(LocalWebWidgetStateStore(directory: folder).state(forPage: page), ["level": "7", "best": "12"])
        var corrupted = rewritten
        corrupted[corrupted.startIndex + 4] ^= 0xff
        XCTAssertNil(LocalWebWidgetState.decode(corrupted))
        XCTAssertNil(LocalWebWidgetState.decode(Data("[1]".utf8)))
    }

    func testATemporaryChatKeepsStateInMemoryOnly() {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LocalWebWidgetStateStore(directory: nil)
        store.apply([["op": "set", "key": "level", "value": "2"]], forPage: page)
        store.flush()
        XCTAssertEqual(store.state(forPage: page), ["level": "2"])
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
    }

    func testTheSeedIsEscapedForAScript() {
        let script = LocalWebWidgetState.script(seed: ["name": "</script><b>\"x\" & 'y'", "line": "a\u{2028}b"])
        XCTAssertFalse(script.contains("</script>"))
        XCTAssertTrue(script.contains("\\u003c\\/script\\u003e"))
        XCTAssertTrue(script.contains("\\u2028"))
        XCTAssertTrue(script.contains("messageHandlers.\(LocalWebWidget.messageHandler)"))
        XCTAssertTrue(script.contains("Object.defineProperty(window, \"localStorage\""))
    }

    private final class Recorder: NSObject, WKScriptMessageHandler {
        var ops: [Any] = []

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any], body["type"] as? String == "state", let ops = body["ops"] as? [Any] {
                self.ops.append(contentsOf: ops)
            }
        }
    }

    private func webView(seed: [String: String], recorder: Recorder) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: LocalWebWidgetState.script(seed: seed), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(recorder, name: LocalWebWidget.messageHandler)
        return WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: configuration)
    }

    private func evaluate(_ view: WKWebView, _ script: String) -> Any? {
        var result: Any?
        let done = expectation(description: script)
        view.evaluateJavaScript(script) { value, _ in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    private final class Loader: NSObject, WKNavigationDelegate {
        var finished: (() -> Void)?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished?()
            finished = nil
        }
    }

    private func load(_ view: WKWebView, _ html: String) {
        let loader = Loader()
        let done = expectation(description: "load")
        loader.finished = {
            done.fulfill()
        }
        view.navigationDelegate = loader
        view.loadHTMLString(html, baseURL: nil)
        wait(for: [done], timeout: 10)
        view.navigationDelegate = nil
    }

    func testLocalStorageSurvivesAReloadOnAnOpaqueOrigin() {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LocalWebWidgetStateStore(directory: folder)
        let page = "<html><body><script>localStorage.setItem('best', '7'); localStorage.level = 3; document.title = localStorage.getItem('best') + '/' + localStorage.length;</script></body></html>"

        let first = Recorder()
        let view = webView(seed: store.state(forPage: self.page), recorder: first)
        load(view, page)
        XCTAssertEqual(evaluate(view, "document.title") as? String, "7/2")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        store.apply(first.ops, forPage: self.page)
        store.flush()
        XCTAssertEqual(store.state(forPage: self.page), ["best": "7", "level": "3"])

        let reloaded = LocalWebWidgetStateStore(directory: folder)
        let second = Recorder()
        let again = webView(seed: reloaded.state(forPage: self.page), recorder: second)
        load(again, "<html><body></body></html>")
        XCTAssertEqual(evaluate(again, "localStorage.getItem('best')") as? String, "7")
        XCTAssertEqual(evaluate(again, "localStorage.level") as? String, "3")
        XCTAssertEqual(evaluate(again, "Object.keys(localStorage).sort().join(',')") as? String, "best,level")
        XCTAssertEqual(evaluate(again, "(function () { try { localStorage.setItem('big', 'x'.repeat(\(LocalWebWidgetState.maxValueBytes + 1))); return 'stored'; } catch (error) { return error.name; } })()") as? String, "QuotaExceededError")
        XCTAssertEqual(evaluate(again, "sessionStorage.setItem('t', '1'); sessionStorage.getItem('t')") as? String, "1")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(second.ops.isEmpty, "sessionStorage and refused writes post nothing")
    }
}
