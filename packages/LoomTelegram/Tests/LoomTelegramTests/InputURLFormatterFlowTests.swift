import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class InputURLFormatterFlowTests: XCTestCase {
    func testExistingURLIsDecodedAndTheEditedFieldsAreReturnedOnSubmit() throws {
        let flow = try Flow(text: "Original", defaultURL: "https://example.com/Some%20Path")
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("https://example.com/Some Path"))
        XCTAssertEqual(flow.calls, ["decode:https://example.com/Some%20Path"])
        try flow.edit("text", to: "Updated\nlabel")
        let url = "https://example.com/Path?Key=Value"
        try flow.edit("url", to: "  \(url) ")
        flow.recognize(url, as: url, host: "example.com")
        try flow.submit("url")
        XCTAssertEqual(flow.calls, ["decode:https://example.com/Some%20Path", "detect:\(url)", "done"])
        XCTAssertEqual(flow.results, [.record(["text": "Updated\nlabel", "url": .string(url)])])
        XCTAssertEqual(flow.runtime.value(of: "text"), .string("Updated\nlabel"))
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("  \(url) "))
    }

    func testMissingOrUndecodableDefaultUsesClipboardAndCloseDoesNotReturnAResult() throws {
        let flow = try Flow(defaultURL: "bad%ZZ", clipboard: "https://example.com/")
        let delivered = expectation(description: "Clipboard reply reached the runtime")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls, ["decode:bad%ZZ", "clipboard"])
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("https://example.com/"))
        XCTAssertFalse(flow.runtime.handle("close"))
        XCTAssertTrue(flow.results.isEmpty)

        let empty = try Flow()
        XCTAssertEqual(empty.calls, ["decode:", "clipboard"])
        XCTAssertEqual(empty.runtime.value(of: "url"), .string(""))
    }

    func testUnchangedDefaultRetainsEscapedURLDelimiters() throws {
        let url = "https://example.com/Path%3FKey"
        let flow = try Flow(text: "Label", defaultURL: url)
        flow.recognize(url, as: url, host: "example.com")
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("https://example.com/Path?Key"))
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["decode:\(url)", "detect:\(url)", "done"])
        XCTAssertEqual(flow.results, [.record(["text": "Label", "url": .string(url)])])
    }

    func testEmptyLabelAndMalformedURLShakeWithoutClosing() throws {
        let flow = try Flow(defaultURL: "")
        XCTAssertEqual(flow.calls, ["decode:"])
        XCTAssertTrue(flow.runtime.handle("primary"))
        try flow.edit("text", to: "Label")
        try flow.edit("url", to: "prefix example.com suffix")
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["decode:", "shake:text", "detect:prefix example.com suffix", "shake:url"])
        XCTAssertTrue(flow.results.isEmpty)
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("prefix example.com suffix"))
    }

    func testAllowedHostsRequireAnExactMatchOnTheReturnedLink() throws {
        let flow = try Flow(text: "Label", defaultURL: "", hosts: ["T.ME", "telegram.me"])
        for input in ["t.me.evil.example", "https://t.me@evil.example/", "t.me/path"] {
            flow.recognize(input, as: "https://evil.example/", host: "evil.example")
            try flow.edit("url", to: input)
            XCTAssertTrue(flow.runtime.handle("primary"))
            XCTAssertEqual(Array(flow.calls.suffix(3)), ["detect:\(input)", "alert:Only T.ME, telegram.me links are allowed", "shake:url"])
            XCTAssertTrue(flow.results.isEmpty)
        }
        try flow.edit("url", to: "person@t.me")
        flow.recognize("person@t.me", as: "person@t.me", host: "t.me", user: "person", hasScheme: false)
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(Array(flow.calls.suffix(3)), ["detect:person@t.me", "alert:Only T.ME, telegram.me links are allowed", "shake:url"])
        XCTAssertTrue(flow.results.isEmpty)
        let url = "https://t.me/Channel"
        flow.recognize("T.ME/Channel", as: url, host: "T.ME")
        try flow.edit("url", to: "T.ME/Channel")
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(Array(flow.calls.suffix(2)), ["detect:T.ME/Channel", "done"])
        XCTAssertEqual(flow.results, [.record(["text": "Label", "url": .string(url)])])
        XCTAssertEqual(flow.runtime.value(of: "url"), .string("T.ME/Channel"))
    }

    func testClearingAnExistingLinkReturnsNilEvenWithAnAllowlist() throws {
        let flow = try Flow(text: "Label", defaultURL: "https://t.me/Channel", hosts: ["t.me"])
        try flow.edit("url", to: "")
        try flow.submit("text")
        XCTAssertEqual(flow.calls, ["decode:https://t.me/Channel", "done"])
        XCTAssertEqual(flow.results, [.record(["text": "Label", "url": .null])])
        XCTAssertEqual(flow.runtime.value(of: "url"), .string(""))
    }

    func testLegacyEntriesOrderL10nKeysAndCounterLimit() throws {
        func items(in runtime: LoomRuntime) -> [Element] {
            var out: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .text || $0.kind == .textField { out.append($0) } }
            return out
        }

        let filled = try Flow(text: "Telegram", defaultURL: "https://telegram.org/")
        let filledItems = items(in: filled.runtime)
        XCTAssertEqual(filledItems.map(\.kind), [.text, .textField, .text, .textField])
        XCTAssertEqual(filledItems[0].style.text, "InputFormatter.Text.Header")
        XCTAssertEqual(filledItems[1].style.id, "text")
        XCTAssertEqual(filledItems[1].style.text, "Telegram")
        XCTAssertEqual(filledItems[1].style.placeholder, "InputFormatter.Text.Placeholder")
        XCTAssertFalse(filledItems[1].style.secure)
        XCTAssertEqual(filledItems[2].style.text, "InputFormatter.URL.Header")
        XCTAssertEqual(filledItems[3].style.id, "url")
        XCTAssertEqual(filledItems[3].style.text, "https://telegram.org/")
        XCTAssertEqual(filledItems[3].style.placeholder, "InputFormatter.URL.Placeholder")
        XCTAssertFalse(filledItems[3].style.secure)

        let empty = try Flow(text: "", defaultURL: "")
        let emptyItems = items(in: empty.runtime)
        XCTAssertEqual(emptyItems.map(\.kind), [.text, .textField, .text, .textField])
        XCTAssertEqual(emptyItems[0].style.text, "InputFormatter.Text.Header")
        XCTAssertEqual(emptyItems[1].style.text, "")
        XCTAssertEqual(emptyItems[1].style.placeholder, "InputFormatter.Text.Placeholder")
        XCTAssertEqual(emptyItems[2].style.text, "InputFormatter.URL.Header")
        XCTAssertEqual(emptyItems[3].style.text, "")
        XCTAssertEqual(emptyItems[3].style.placeholder, "InputFormatter.URL.Placeholder")

        try filled.edit("text", to: String(repeating: "a", count: 6666))
        XCTAssertEqual(items(in: filled.runtime).filter { $0.kind == .text }.map(\.style.text), [
            "InputFormatter.Text.Header",
            "3334",
            "InputFormatter.URL.Header",
        ])
        try filled.edit("url", to: String(repeating: "b", count: 10001))
        XCTAssertEqual(items(in: filled.runtime).filter { $0.kind == .text }.map(\.style.text), [
            "InputFormatter.Text.Header",
            "3334",
            "InputFormatter.URL.Header",
            "-1",
        ])
    }

    private final class Flow {
        var runtime: LoomRuntime!
        var calls: [String] = []
        var results: [Value] = []
        var links: [String: String] = [:]
        var authorities: [String: Value] = [:]

        init(text: String = "", defaultURL: String? = nil, clipboard: String? = nil, hosts: [String] = []) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.urlformatter.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implement("inputURL.decode") { [weak self] args in
                self?.calls.append("decode:" + args[0].text)
                return args[0].asString?.removingPercentEncoding.map(Value.string) ?? .null
            }
            libraries.implementAction("inputURL.readClipboard") { [weak self] args, call in
                self?.calls.append("clipboard")
                call.send(args[0].text, [clipboard.map(Value.string) ?? .null])
            }
            libraries.implement("inputURL.detect") { [weak self] args in
                self?.calls.append("detect:" + args[0].text)
                return self?.links[args[0].text].map(Value.string) ?? .null
            }
            libraries.implement("inputURL.normalize") { args in args[0] }
            libraries.implement("inputURL.authority") { [weak self] args in
                self?.authorities[args[0].text] ?? .null
            }
            libraries.implementAction("ui.alert") { [weak self] args, _ in self?.calls.append("alert:" + args[0].text) }
            libraries.implementAction("ui.shake") { [weak self] args, _ in self?.calls.append("shake:" + args[0].text) }
            libraries.implementAction("ui.done") { [weak self] args, _ in
                self?.calls.append("done")
                self?.results.append(args[0])
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.title, "InputFormatter.URL.Header")
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertEqual(document.meta["button"], .string("Modal.OK"))
            XCTAssertEqual(document.meta["closeButton"], .bool(true))
            XCTAssertEqual(document.meta["width"], .int(320))
            XCTAssertEqual(document.meta["height"], .int(300))
            XCTAssertEqual(document.meta["returnKey"], .string("primary"))
            XCTAssertEqual(document.meta["analytics"], .string("app.link_input"))
            let state: [String: Value] = ["text": .string(text), "defaultURL": defaultURL.map(Value.string) ?? .null, "hosts": .list(hosts.map(Value.string))]
            let environment = DefaultEnvironment(strings: ["URL.Link.OnlyAllowed": "Only %@ links are allowed"])
            runtime = LoomRuntime(document: document, environment: environment, initialState: state, libraries: libraries, trust: .app)
            XCTAssertTrue(runtime.handle("appear"))
            _ = runtime.flush()
        }

        func recognize(_ candidate: String, as url: String, host: Value, user: Value = .null, hasScheme: Bool = true) {
            links[candidate] = url
            authorities[url] = .record(["host": host, "user": user, "hasScheme": .bool(hasScheme)])
        }

        func edit(_ id: String, to text: String) throws {
            let field = try field(id)
            runtime.set(id, .string(text))
            runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field)
            _ = runtime.flush()
        }

        func submit(_ id: String) throws {
            let field = try field(id)
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        }

        private func field(_ id: String) throws -> Element {
            func find(_ element: Element) -> Element? {
                if element.kind == .textField, element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(runtime.root))
        }
    }
}
