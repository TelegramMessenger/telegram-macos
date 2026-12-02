import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ProxyAlertFlowTests: XCTestCase {
    func testConnectionDetailsAndStatusUpdatesInTheAlertFooter() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("AlertsUI/Sources/AlertsUI/Loom/alerts.table_footer.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app)
        let runtime = LoomRuntime(document: document, trust: .app)

        let socks = ["Server", "proxy.example", "Port", "1080", "Username", "sam", "Password", "secret"]
        let mtp = ["Server", "proxy.example", "Port", "443", "Secret", String(repeating: "ab", count: 16)]
        let web = ["Server", "proxy.example/relay"]
        for (details, status) in [(socks, "Check Status"), (socks, "checking..."), (socks, "unavailable"), (mtp, "75 ms ping"), (web, "not tested")] {
            let expected = details + ["Status", status]
            let rows: [Value] = stride(from: 0, to: expected.count, by: 2).map { i in
                let title = expected[i]
                let value = expected[i + 1]
                return [
                    "id": .string(String(i / 2)), "title": .string(title), "spans": [["text": .string(value)]],
                    "spoken": .string("\(title): \(value)"), "icon": "", "badge": "", "titleHeight": 16, "reserve": 0,
                ]
            }
            runtime.set("table", ["column": 90, "titleColor": "secondary", "rows": .list(rows)])
            _ = runtime.flush()
            var rendered: [String] = []
            runtime.root.forEachDescendant { element in
                if element.kind == .text {
                    rendered.append(element.style.text.isEmpty ? LoomSpans.plainText(element.style.spans) : element.style.text)
                }
            }
            XCTAssertEqual(rendered, expected)
        }
    }
}
