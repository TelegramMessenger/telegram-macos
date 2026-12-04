import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ComplicatedReportFlowTests: XCTestCase {
    private final class Calls {
        var options: [Value] = []
        var opened: [Value] = []
        var results: [Value] = []
        var links: [Value] = []
        var shakes: [Value] = []
        var reply: ((Value) -> Void)?
        var cancellations = 0
    }

    private let firstOption: Value = ["id": "AAE=", "text": "Spam", "inner": .null]
    private let secondOption: Value = ["id": "/wA=", "text": "Spam", "inner": .null]

    private func optionsPage(_ options: [Value]) -> Value {
        ["kind": "list", "title": "Reason", "options": .list(options)]
    }

    private func commentPage(optional: Bool) -> Value {
        ["kind": "comment", "title": "Details", "id": "AAI=", "optional": .bool(optional)]
    }

    private func response(_ page: Value) -> Value {
        ["received": true, "page": page]
    }

    private func screen(_ calls: Calls, page: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ReportUI/Sources/ReportUI/Loom/report.complicated.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("report.request") { args, _, update in
            let option = args.first ?? .null
            guard option != .null else {
                update(.null)
                return {}
            }
            calls.options.append(option)
            calls.reply = update
            return {
                calls.reply = nil
                calls.cancellations += 1
            }
        }
        libraries.implementAction("report.openPage") { args, _ in calls.opened.append(args[0]) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0]) }
        libraries.implementAction("navigate.link") { args, _ in calls.links.append(args[0]) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("report.reason"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, initialState: ["page": page, "heading": "Choose a reason", "info": "[Learn more](https://example.com)"], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching predicate: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func visit(_ element: Element) {
            if predicate(element) { result.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(elements(runtime) { $0.style.id == id }.first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    func testOptionsAndHelpUseTheServerOrderAndLink() throws {
        let calls = Calls()
        let runtime = try screen(calls, page: optionsPage([firstOption, secondOption]))
        XCTAssertEqual(elements(runtime) { $0.kind == .text }.map(\.style.text), ["CHOOSE A REASON", "Spam", "Spam", "[Learn more](https://example.com)"])
        XCTAssertTrue(runtime.handle("link", [.string("https://example.com")]))
        XCTAssertEqual(calls.links, [.string("https://example.com")])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.options.isEmpty)
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testRepeatedTapsWhilePendingSendOneRequestAndPushTheReturnedPage() throws {
        let calls = Calls()
        let runtime = try screen(calls, page: optionsPage([firstOption, secondOption]))
        try tap("option.1", in: runtime)
        try tap("option.0", in: runtime)
        XCTAssertEqual(calls.options, [secondOption])
        XCTAssertEqual(runtime.value(of: "choice"), secondOption)

        let next = optionsPage([firstOption])
        try XCTUnwrap(calls.reply)(response(next))
        _ = runtime.flush()
        XCTAssertEqual(calls.opened, [next])
        XCTAssertEqual(calls.cancellations, 1)
        XCTAssertEqual(runtime.value(of: "choice"), .some(.null))

        try tap("option.1", in: runtime)
        try XCTUnwrap(calls.reply)(response(next))
        _ = runtime.flush()
        XCTAssertEqual(calls.options, [secondOption, secondOption])
        XCTAssertEqual(calls.opened, [next, next])

        let nested = try screen(calls, page: next)
        try tap("option.0", in: nested)
        try XCTUnwrap(calls.reply)(response(commentPage(optional: false)))
        _ = nested.flush()
        XCTAssertEqual(calls.options, [secondOption, secondOption, firstOption])
        XCTAssertEqual(calls.opened, [next, next, commentPage(optional: false)])
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testEmptyReplyAllowsRetryAndTerminalReplyClosesOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls, page: optionsPage([firstOption]))
        try tap("option.0", in: runtime)
        try XCTUnwrap(calls.reply)(["received": false])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "choice"), .some(.null))
        XCTAssertTrue(calls.opened.isEmpty)
        XCTAssertTrue(calls.results.isEmpty)

        try tap("option.0", in: runtime)
        try XCTUnwrap(calls.reply)(response(.null))
        _ = runtime.flush()
        try tap("option.0", in: runtime)
        XCTAssertEqual(calls.options, [firstOption, firstOption])
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testRequiredCommentShakesForEmptyOrOverLimitAndSendsUsingTheReplyId() throws {
        let calls = Calls()
        let runtime = try screen(calls, page: commentPage(optional: false))
        XCTAssertEqual(elements(runtime) { $0.kind == .media && $0.style.image == "lottie:police" }.count, 1)
        XCTAssertEqual(elements(runtime) { $0.kind == .textField && $0.style.id == "comment" }.count, 1)
        try tap("send", in: runtime)
        runtime.set("comment", .string(String(repeating: "🙂", count: 65)))
        XCTAssertTrue(runtime.handle("submit", [.string("comment")]))
        XCTAssertEqual(calls.shakes, [.string("comment"), .string("comment")])
        XCTAssertTrue(calls.results.isEmpty)

        let comment = String(repeating: "🙂", count: 64)
        runtime.set("comment", .string(comment))
        XCTAssertTrue(runtime.handle("primary"))
        try tap("send", in: runtime)
        XCTAssertEqual(calls.results, [["id": "AAI=", "text": .string(comment)]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertTrue(calls.options.isEmpty)
    }

    func testOptionalCommentCanBeSubmittedEmptyWithReturn() throws {
        let calls = Calls()
        let runtime = try screen(calls, page: commentPage(optional: true))
        XCTAssertTrue(runtime.handle("submit", [.string("comment")]))
        XCTAssertEqual(calls.results, [["id": "AAI=", "text": ""]])
        XCTAssertTrue(calls.shakes.isEmpty)
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }
}
