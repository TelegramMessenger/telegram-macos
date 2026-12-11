import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class PollResultFlowTests: XCTestCase {
    private func option(voters: Int, total: Int = 24, loaded: Bool = true, loading: Bool = false, canLoadMore: Bool = true) -> Value {
        .record([
            "count": .int(total),
            "loaded": .bool(loaded), "loading": .bool(loading), "canLoadMore": .bool(canLoadMore),
            "voters": .list((0..<voters).map { index in
                .record([
                    "id": .string(String(1000 + index)), "name": .string("Voter \(index)"),
                    "avatar": .string("peer:\(1000 + index)"), "date": .string("Today at 10:30"),
                    "badge": "", "mark": "", "markWidth": .int(16), "leftMark": "", "trustKey": ""
                ])
            })
        ])
    }

    private final class Fixture {
        let runtime: LoomRuntime
        var publish: ((Value) -> Void)?
        var calls: [String] = []
        var menus: [Value] = []

        init(quiz: Bool = false, focus: Value = .null, votes: Int = 24, lazy: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PollResultsUI/Sources/PollResultsUI/Loom/poll.results.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let environment = DefaultEnvironment(strings: [
                "Chat.Poll.TotalVotes1_other": "%d votes",
                "Chat.Quiz.TotalVotes_other": "%d answers",
                "PollResults.Collapse": "[Collapse]()"
            ])
            runtime = LoomRuntime(document: document, environment: environment, initialState: [
                "quiz": .bool(quiz), "focus": focus, "total": .int(24),
                "ballot": .list([[
                    "id": "AQ==", "text": .list([.string("River trail")]), "votes": .int(votes),
                    "voteRatio": .double(Double((Float(votes) * 100) / 24))
                ]])
            ], lazy: lazy, trust: .app)
            libraries.implementSource("pollResults.state") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.publish = nil }
            }
            for name in ["pollResults.loadMore", "pollResults.copy", "ui.reveal", "ui.done"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append("\(name) \(args.first?.text ?? "")")
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, _ in self?.menus.append(args[1]) }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.handle("appear")
            _ = runtime.flush()
        }

        func update(_ option: Value, canCopy: Bool = true) throws {
            let publish = try XCTUnwrap(publish)
            publish(.record([
                "question": .list([.string("Which route?")]),
                "canCopy": .bool(canCopy), "pages": .record(["AQ==": option])
            ]))
            _ = runtime.flush()
        }

        func element(_ id: String, in root: Element? = nil) -> Element? {
            guard let element = root ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            return element.children.lazy.compactMap { self.element(id, in: $0) }.first
        }

        func perform(_ id: String, _ action: (Element) -> Int32?, arguments: [Value] = []) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(action(element), id), on: element, arguments: arguments)
            _ = runtime.flush()
        }
    }

    func testPlaceholdersPagingCollapseAndOpenProfile() throws {
        let fixture = try Fixture(focus: "AQ==")
        XCTAssertEqual(fixture.calls, ["ui.reveal option-AQ=="])
        XCTAssertEqual(fixture.runtime.value(of: "title"), .string("PollResults.Title.Poll"))
        XCTAssertEqual(fixture.runtime.value(of: "subtitle"), .string("24 votes"))
        XCTAssertNil(fixture.element("question"))

        try fixture.update(option(voters: 0, loaded: false, loading: true))
        XCTAssertNotNil(fixture.element("placeholder-AQ==-9"))
        XCTAssertNil(fixture.element("placeholder-AQ==-10"))
        XCTAssertEqual(fixture.element("more-AQ==")?.style.disabled, true)
        try fixture.perform("more-AQ==", { $0.style.onTap })
        XCTAssertEqual(fixture.calls, ["ui.reveal option-AQ=="])

        try fixture.update(option(voters: 10))
        XCTAssertNotNil(fixture.element("option-AQ=="))
        XCTAssertNotNil(fixture.element("voter-AQ==-1009"))
        try fixture.perform("more-AQ==", { $0.style.onTap })
        XCTAssertEqual(fixture.calls.last, "pollResults.loadMore AQ==")

        try fixture.update(option(voters: 10, loading: true))
        XCTAssertNotNil(fixture.element("loading-AQ=="))
        XCTAssertNil(fixture.element("more-AQ=="))

        try fixture.update(option(voters: 24, canLoadMore: false))
        XCTAssertNotNil(fixture.element("voter-AQ==-1023"))
        XCTAssertNil(fixture.element("loading-AQ=="))
        try fixture.perform("collapse-AQ==", { $0.style.onLink }, arguments: [.string("")])
        XCTAssertNil(fixture.element("voter-AQ==-1010"))
        XCTAssertNotNil(fixture.element("more-AQ=="))
        try fixture.perform("more-AQ==", { $0.style.onTap })
        XCTAssertNotNil(fixture.element("voter-AQ==-1023"))
        XCTAssertEqual(fixture.calls.filter { $0.hasPrefix("pollResults.loadMore") }, ["pollResults.loadMore AQ=="])
        try fixture.perform("voter-AQ==-1023", { $0.style.onTap })
        XCTAssertEqual(fixture.calls.last, "ui.done 1023")
        XCTAssertEqual(fixture.runtime.value(of: "expanded"), .record(["AQ==": .bool(true)]))
    }

    func testOptionHeadersAreStickyInTheLazyList() throws {
        let fixture = try Fixture(votes: 2, lazy: true)
        try fixture.update(option(voters: 2, total: 2, canLoadMore: false))
        let list = try XCTUnwrap(fixture.runtime.lazyForEaches.first)
        XCTAssertEqual(list.stickyRows, [1])
        fixture.runtime.realize(list, row: 1)
        XCTAssertNotNil(fixture.element("option-AQ=="))
    }

    func testQuizCopyMenuFollowsPermissionChanges() throws {
        let fixture = try Fixture(quiz: true, votes: 2)
        try fixture.update(option(voters: 2, total: 2, canLoadMore: false))
        XCTAssertEqual(fixture.runtime.value(of: "title"), .string("PollResults.Title.Quiz"))
        XCTAssertEqual(fixture.runtime.value(of: "subtitle"), .string("24 answers"))
        let selectable = try XCTUnwrap(fixture.element("question-text"))
        XCTAssertTrue(selectable.style.selectable)
        try fixture.perform("question", { $0.style.onMenu })
        try fixture.perform("option-AQ==", { $0.style.onMenu })
        XCTAssertEqual(fixture.menus.count, 2)
        XCTAssertTrue(fixture.runtime.handle("copyField", [.string("question")]))
        XCTAssertTrue(fixture.runtime.handle("copyField", [.string("AQ==")]))
        XCTAssertEqual(fixture.calls, ["pollResults.copy question", "pollResults.copy AQ=="])

        try fixture.update(option(voters: 2, total: 2, canLoadMore: false), canCopy: false)
        XCTAssertFalse(try XCTUnwrap(fixture.element("question-text")).style.selectable)
        XCTAssertFalse(fixture.element("question-text") === selectable)
        XCTAssertFalse(try XCTUnwrap(fixture.element("answer-AQ==")).style.selectable)
        try fixture.perform("question", { $0.style.onMenu })
        try fixture.perform("option-AQ==", { $0.style.onMenu })
        XCTAssertTrue(fixture.runtime.handle("copyField", [.string("question")]))
        XCTAssertEqual(fixture.menus.count, 2)
        XCTAssertEqual(fixture.calls, ["pollResults.copy question", "pollResults.copy AQ=="])
    }
}
