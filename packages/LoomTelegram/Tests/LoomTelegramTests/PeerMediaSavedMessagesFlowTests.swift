import XCTest
@testable import LoomCompiler
@testable import LoomUI
@testable import LoomCore
import LoomTelegram

final class PeerMediaSavedMessagesFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the messages saved from this peer (Saved Messages thread of the peer) are shown as drawn chat rows (compact items, the legacy ChatRowItem hosted where no drawn form exists) in 100-message windows, loading state first, the ChatEmpty.SavedMessages pill when empty: testHistoryPagingAndHostedRowActions, testSearchHeaderEventsLoadingResultsAndClear",
        "scrolling to the end loads older messages, back to the top newer ones; never while loading or searching: testHistoryPagingAndHostedRowActions, testSearchHeaderEventsLoadingResultsAndClear",
        "Cmd+F / the header search button toggles search; typing searches the thread (searchMessages), clearing restores the history: testSearchHeaderEventsLoadingResultsAndClear (peerMediaSavedMessages.search)",
        "poll voting (select, submit, retract), closing a poll and revealing media in a row: testHistoryPagingAndHostedRowActions (vote, closePoll, revealMedia)",
        "testHistoryPagingAndHostedRowActions checks that a generic vote error or an unrestricted poll shows the UnknownError alert and that a poll restriction shows a localized toast",
        "reactions in a row play their effect through EmojiScreenEffect (runReactionEffect, the effects follow scrolling) in PeerMediaSavedMessagesLoomLibrary, as legacy",
        "the peer's chat wallpaper behind bubbles outside the profile: testHistoryPagingAndHostedRowActions (wallpaper)",
        "rows keep their identity across pages; the history subscription stops with the screen: testHistoryPagingAndHostedRowActions",
        "opening peers, chats and quoted messages, cross-row text selection (ChatSelectText over LoomChatRows, E-146) and vote haptics run in the hosted chat rows (PeerMediaSavedMessagesLoomLibrary), not in the document",
    ]

    private final class Calls {
        var actions: [(String, [Value])] = []
        var publish: ((Value) -> Void)?
        var stopped = false
    }

    private final class Fixture {
        let runtime: LoomRuntime
        let calls = Calls()

        init() throws {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let directory = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
            let path = directory.appendingPathComponent("peermedia.savedmessages.loom")
            let source = try String(contentsOf: path, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implement("chatHistoryDrawn.presentation") { _ in .null }
            let calls = self.calls
            libraries.implementSource("peerMediaSavedMessages.state") { _, _, update in
                calls.publish = update
                update(Self.data(hasHistory: false))
                return { calls.stopped = true }
            }
            for name in ["search", "page", "vote", "closePoll", "revealMedia"].map({ "peerMediaSavedMessages.\($0)" }) + ["ui.info", "ui.toast"] {
                libraries.implementAction(name) { values, _ in
                    calls.actions.append((name, values))
                }
            }
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                    modules: LoomModules.fileResolver(root: directory), sourceID: path.path)
            XCTAssertEqual(compiled.encoded(), try LoomScreenBuild.binary(at: directory.appendingPathComponent("peermedia.savedmessages.loomb"), profile: .telegram))
            runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func data(query: String = "", hasHistory: Bool = true, hasSearchResult: Bool = false,
                         embedded: Bool = false, bubbled: Bool = false, rows: [Value] = []) -> Value {
            ["ready": true, "query": .string(query), "hasHistory": .bool(hasHistory), "hasSearchResult": .bool(hasSearchResult),
             "isEmbeddedInProfile": .bool(embedded), "bubbled": .bool(bubbled), "rows": .list(rows)]
        }

        func setData(_ data: Value) {
            calls.publish?(data)
            if case let .record(fields) = data { runtime.set("rows", fields["rows"] ?? .list([])) }
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == id { result = element }
            }
            return result ?? runtime.realizeRow(withId: id)
        }

        func send(_ event: String, _ arguments: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, arguments))
            _ = runtime.flush()
        }

        func tapHostedRow(_ id: Int, event: String, values: [Value] = []) throws {
            let row = try XCTUnwrap(element("m\(id)"))
            var hosted = row.kind == .media && row.style.image == "chathistory:\(id)"
            row.forEachDescendant { if $0.kind == .media, $0.style.image == "chathistory:\(id)" { hosted = true } }
            XCTAssertTrue(hosted)
            send(event, [.int(id)] + values)
        }

        func assertCalls(_ expected: [(String, [Value])], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.actions.map(\.0), expected.map(\.0), file: file, line: line)
            XCTAssertEqual(calls.actions.map(\.1), expected.map(\.1), file: file, line: line)
        }
    }

    func testHistoryPagingAndHostedRowActions() throws {
        let screen = try Fixture()
        XCTAssertNotNil(screen.element("saved_loading"))
        XCTAssertEqual(screen.element("saved_loading")?.style.accessibilityLabel, "VoiceOver.Common.Loading")
        screen.send("scrollEnd")
        screen.send("savedScrollTop")
        XCTAssertTrue(screen.calls.actions.isEmpty)

        let initial = Fixture.data(bubbled: true, rows: [12, 8])
        screen.setData(initial)
        let row = try XCTUnwrap(screen.element("m8"))
        let options: Value = ["AQ=="]
        try screen.tapHostedRow(8, event: "savedVote", values: [options, false])
        try screen.tapHostedRow(8, event: "savedVote", values: [options, true])
        try screen.tapHostedRow(8, event: "savedVote", values: [.list([]), true])
        try screen.tapHostedRow(8, event: "savedClosePoll")
        try screen.tapHostedRow(12, event: "savedRevealMedia", values: ["11:0:12"])
        screen.send("savedVoteFailed", [.null])
        screen.send("savedVoteFailed", [["countries": [], "restrictToSubscribers": false, "channelName": ""]])
        screen.send("savedVoteFailed", [["countries": [], "restrictToSubscribers": true, "channelName": ""]])
        screen.send("scrollEnd")
        screen.send("savedScrollTop")
        screen.assertCalls([
            ("peerMediaSavedMessages.vote", [8, options, false]),
            ("peerMediaSavedMessages.vote", [8, options, true]),
            ("peerMediaSavedMessages.vote", [8, .list([]), true]),
            ("peerMediaSavedMessages.closePoll", [8]),
            ("peerMediaSavedMessages.revealMedia", [12, "11:0:12"]),
            ("ui.info", ["UnknownError"]),
            ("ui.info", ["UnknownError"]),
            ("ui.toast", ["ChatMessageMenuItems.OnlyOldSubscribersCanVote"]),
            ("peerMediaSavedMessages.page", ["older"]),
            ("peerMediaSavedMessages.page", ["newer"]),
        ])
        let withWallpaper = screen.runtime.root.subtreeCount
        screen.setData(Fixture.data(embedded: true, bubbled: true, rows: [8, 4]))
        XCTAssertLessThan(screen.runtime.root.subtreeCount, withWallpaper)
        XCTAssertNotNil(row)
        XCTAssertNotNil(screen.element("m8"))
        XCTAssertNil(screen.element("m12"))
        XCTAssertNotNil(screen.element("m4"))
        screen.runtime.stopSources()
        XCTAssertTrue(screen.calls.stopped)
    }

    func testSearchHeaderEventsLoadingResultsAndClear() throws {
        let screen = try Fixture()
        let history = Fixture.data(rows: [6, 5])
        screen.setData(history)
        screen.send("savedToggleSearch")
        XCTAssertEqual(screen.runtime.value(of: "search"), ["active": true, "query": "", "responder": false])
        screen.send("savedEditSearch", [true, "budget", true])
        XCTAssertEqual(screen.runtime.value(of: "search"), ["active": true, "query": "budget", "responder": true])
        screen.send("savedEditSearch", [true, "budget", false])
        XCTAssertEqual(screen.runtime.value(of: "search"), ["active": true, "query": "budget", "responder": false])
        screen.setData(Fixture.data(query: "budget"))
        XCTAssertNotNil(screen.element("saved_loading"))
        XCTAssertNil(screen.element("m6"))

        screen.setData(Fixture.data(query: "budget", hasHistory: false, hasSearchResult: true, rows: [5]))
        XCTAssertNotNil(screen.element("m5"))
        screen.send("scrollEnd")
        screen.send("savedScrollTop")
        screen.send("savedEditSearch", [true, "no matches", true])
        screen.setData(Fixture.data(query: "no matches", hasSearchResult: true))
        XCTAssertNotNil(screen.element("saved_empty"))
        var emptyText = false
        screen.runtime.root.forEachDescendant { if $0.style.text == "ChatEmpty.SavedMessages" { emptyText = true } }
        XCTAssertTrue(emptyText)
        screen.send("savedToggleSearch")
        screen.setData(history)
        XCTAssertEqual(screen.runtime.value(of: "search"), ["active": false, "query": "", "responder": false])
        XCTAssertEqual(screen.runtime.value(of: "data"), history)
        XCTAssertNil(screen.element("saved_empty"))
        XCTAssertNotNil(screen.element("m6"))
        screen.assertCalls([
            ("peerMediaSavedMessages.search", ["budget"]),
            ("peerMediaSavedMessages.search", ["no matches"]),
            ("peerMediaSavedMessages.search", [""]),
        ])
    }
}
