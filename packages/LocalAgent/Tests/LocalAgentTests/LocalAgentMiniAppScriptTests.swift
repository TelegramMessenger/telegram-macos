import XCTest
import WebKit
@testable import LocalAgent

@available(macOS 11.0, *)
final class LocalAgentMiniAppScriptTests: LocalAgentTestCase {
    private static let page = """
    <html><head><title>Shop</title><style>
    #list { height: 100px; overflow-y: auto; } .row { height: 60px; } .card { cursor: pointer; }
    </style></head><body>
    <h1>Welcome</h1>
    <p>Pick a plan</p>
    <button id="buy" onclick="document.getElementById('status').innerText = 'clicked ' + event.isTrusted">Buy now</button>
    <div class="card" id="card"><span>Pro plan</span></div>
    <label for="name">Your name</label><input id="name" value="">
    <input id="pass" type="password" value="hunter2" placeholder="Password">
    <select id="size"><option value="s">Small</option><option value="l">Large</option></select>
    <div id="hidden" style="display:none"><button>Ghost</button></div>
    <div id="list"><div class="row">one</div><div class="row">two</div><div class="row">three</div><div class="row">four</div></div>
    <p id="status">idle</p>
    <script>
    window.events = [];
    document.getElementById('name').addEventListener('input', (e) => window.events.push('input:' + e.target.value));
    document.getElementById('card').addEventListener('click', () => { document.getElementById('status').innerText = 'card'; });
    document.getElementById('size').addEventListener('change', (e) => window.events.push('change:' + e.target.value));
    </script></body></html>
    """

    private final class Loader: NSObject, WKNavigationDelegate {
        let done: XCTestExpectation
        init(_ done: XCTestExpectation) {
            self.done = done
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            done.fulfill()
        }
    }

    private var webView: WKWebView!
    private var loader: Loader!

    override func setUp() {
        super.setUp()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 900))
        let loaded = expectation(description: "loaded")
        loader = Loader(loaded)
        webView.navigationDelegate = loader
        webView.loadHTMLString(LocalAgentMiniAppScriptTests.page, baseURL: URL(string: "https://example.org/app"))
        wait(for: [loaded], timeout: 10)
    }

    private func run(_ body: String, _ arguments: [String: Any], page: Bool = false) -> (Any?, String?) {
        let done = expectation(description: "script")
        var output: (Any?, String?) = (nil, nil)
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: page ? .page : .defaultClient) { result in
            switch result {
            case let .success(value):
                output = (value, nil)
            case let .failure(error):
                output = (nil, (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return output
    }

    private func json(_ value: Any?) -> [String: Any] {
        guard let text = value as? String, let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("not JSON: \(String(describing: value))")
            return [:]
        }
        return object
    }

    private func pageText(_ id: String) -> String {
        return run("return document.getElementById(id).innerText", ["id": id], page: true).0 as? String ?? ""
    }

    private func ref(_ page: String, _ needle: String) -> Int? {
        for line in page.split(separator: "\n") where line.contains(needle) {
            let digits = line.dropFirst().prefix(while: { $0.isNumber })
            if let value = Int(digits) {
                return value
            }
        }
        return nil
    }

    func testReadListsTextAndNumberedElementsAndHidesSecrets() {
        let (value, error) = run(LocalAgentMiniAppScript.read, ["limit": 6000])
        XCTAssertNil(error)
        let snapshot = json(value)
        let page = snapshot["page"] as? String ?? ""
        XCTAssertEqual(snapshot["title"] as? String, "Shop")
        XCTAssertTrue(page.contains("Welcome"))
        XCTAssertTrue(page.contains("button \"Buy now\"]"), page)
        XCTAssertTrue(page.contains("button \"Pro plan\"]"), page)
        XCTAssertTrue(page.contains("textbox \"Your name\"]"), page)
        XCTAssertTrue(page.contains("textbox \"Password\" secret]"), page)
        XCTAssertFalse(page.contains("hunter2"))
        XCTAssertFalse(page.contains("Ghost"))
        XCTAssertTrue(page.contains("select") && page.contains("Small | Large"), page)
    }

    func testClickByRefAndByTextReturnsTheNewPage() {
        let page = json(run(LocalAgentMiniAppScript.read, ["limit": 6000]).0)["page"] as? String ?? ""
        let buy = ref(page, "\"Buy now\"")
        XCTAssertNotNil(buy)
        let clicked = json(run(LocalAgentMiniAppScript.click, ["ref": buy ?? 0, "text": "", "limit": 6000, "wait": 0]).0)
        XCTAssertEqual(clicked["clicked"] as? String, "Buy now")
        XCTAssertTrue(pageText("status").hasPrefix("clicked"))
        XCTAssertTrue(((clicked["after"] as? [String: Any])?["page"] as? String ?? "").contains("clicked"))

        _ = run(LocalAgentMiniAppScript.click, ["ref": 0, "text": "pro plan", "limit": 6000, "wait": 0])
        XCTAssertEqual(pageText("status"), "card")

        let (_, missing) = run(LocalAgentMiniAppScript.click, ["ref": 0, "text": "Nonexistent thing", "limit": 6000, "wait": 0])
        XCTAssertTrue(missing?.contains("No element matches") ?? false, missing ?? "")
    }

    func testLabelProbeFindsWhatAClickWouldHit() {
        _ = run(LocalAgentMiniAppScript.read, ["limit": 6000])
        let found = json(run(LocalAgentMiniAppScript.label, ["ref": 0, "text": "Buy"]).0)
        XCTAssertEqual(found["label"] as? String, "Buy now")
        XCTAssertTrue(LocalAgentActionDispatcher.isSensitiveMiniAppLabel(found["label"] as? String ?? ""))
    }

    func testTypeFiresInputEventsAndRefusesPasswords() {
        let page = json(run(LocalAgentMiniAppScript.read, ["limit": 6000]).0)["page"] as? String ?? ""
        let name = ref(page, "\"Your name\"")
        let typed = json(run(LocalAgentMiniAppScript.type, ["ref": name ?? 0, "label": "", "text": "Ann", "clear": true, "submit": false, "limit": 6000, "wait": 0]).0)
        XCTAssertEqual(typed["typed"] as? String, "Your name")
        XCTAssertEqual(run("return document.getElementById('name').value", [:], page: true).0 as? String, "Ann")
        XCTAssertEqual(run("return window.events", [:], page: true).0 as? [String], ["input:Ann"])

        let (_, refused) = run(LocalAgentMiniAppScript.type, ["ref": 0, "label": "Password", "text": "x", "clear": true, "submit": false, "limit": 6000, "wait": 0])
        XCTAssertTrue(refused?.contains("password") ?? false, refused ?? "")
        XCTAssertEqual(run("return document.getElementById('pass').value", [:], page: true).0 as? String, "hunter2")

        _ = run(LocalAgentMiniAppScript.read, ["limit": 6000])
        let size = ref(json(run(LocalAgentMiniAppScript.read, ["limit": 6000]).0)["page"] as? String ?? "", "select")
        _ = run(LocalAgentMiniAppScript.type, ["ref": size ?? 0, "label": "", "text": "large", "clear": true, "submit": false, "limit": 6000, "wait": 0])
        XCTAssertEqual(run("return document.getElementById('size').value", [:], page: true).0 as? String, "l")
    }

    func testScrollMovesTheListThatHoldsAnElement() {
        let page = json(run(LocalAgentMiniAppScript.read, ["limit": 6000]).0)["page"] as? String ?? ""
        XCTAssertTrue(page.contains("one"))
        _ = run("window.__probe = document.querySelector('#list .row')", [:])
        let scrolled = json(run(LocalAgentMiniAppScript.core + "\nconst moved = scroll(document.querySelector('#list .row'), 'down');\nreturn JSON.stringify({ moved: moved, top: document.getElementById('list').scrollTop });", [:]).0)
        XCTAssertEqual(scrolled["moved"] as? Bool, true)
        XCTAssertGreaterThan((scrolled["top"] as? NSNumber)?.intValue ?? 0, 0)
    }

    func testCustomScriptRunsInThePageAndReturnsJSON() {
        let (value, error) = run(LocalAgentMiniAppScript.custom("return { title: document.title, events: window.events.length }"), [:], page: true)
        XCTAssertNil(error)
        XCTAssertEqual(json(value)["title"] as? String, "Shop")
        XCTAssertEqual(json(value)["events"] as? Int, 0)
    }

    func testSensitiveLabels() {
        XCTAssertTrue(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Pay 5 TON"))
        XCTAssertTrue(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Confirm transfer"))
        XCTAssertTrue(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Оплатить"))
        XCTAssertTrue(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Withdrawal"))
        XCTAssertFalse(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Next"))
        XCTAssertFalse(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Settings"))
        XCTAssertFalse(LocalAgentActionDispatcher.isSensitiveMiniAppLabel("Profile"))
    }
}
