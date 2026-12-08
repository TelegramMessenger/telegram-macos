import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelEventLogFlowTests: XCTestCase {
    private static let legacyBehavior = [
        "Load recent actions for the peer, show progress until the first result, then show the history or the channel/group empty state.",
        "Start at the newest event, retain the visible rows during updates, and load older events at the history edge.",
        "Search from the bar or Command-F, forward each changed query and clear it on Escape or cancellation.",
        "Open the info alert with its localized title and explanation.",
        "Wait for administrators behind cancellable progress, open the existing filter modal, and apply its result only on Done.",
        "Keep the query when applying new event and administrator filters, reset the scroll position, and update the subtitle.",
        "Render sent, edited, pinned, and deleted messages with chat rows, plus the service rows and their original-message panels and menus.",
        "Expand and collapse consecutive deletions by one administrator from either the service link or inline reply markup.",
        "Reveal ordinary hidden media directly, require confirmation for sensitive media, and divert to age verification when required.",
        "Open peer info and the focused message from hosted rows, restore the inline audio header on appearance, and show playback from a row.",
        "Keep the native Back and Escape behavior when search is closed.",
    ]

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Harness {
        private final class Probe {
            var calls: [Call] = []
            var history: ((Value) -> Void)?
        }

        let runtime: LoomRuntime
        private let probe: Probe
        var calls: [Call] { probe.calls }

        init(group: Bool = true) throws {
            let libraries = LoomTelegramLibraries.registry()
            let probe = Probe()
            self.probe = probe
            libraries.implementSource("recentActions.history") { [weak probe] _, _, update in
                probe?.history = update
                return {}
            }
            libraries.implementSource("recentActions.older") { [weak probe] args, _, _ in
                if args.first?.asInt != nil { probe?.calls.append(Call("older", args)) }
                return {}
            }
            libraries.implementSource("recentActions.searchButton") { args, _, update in
                update(.record(["image": .string(args[0].isTruthy ? "icon.pipClose" : "icon.chatSearch")]))
                return {}
            }
            for (library, names) in [
                ("recentActions", ["request", "latest", "openFilters", "showInfo", "revealRows", "verifyAge", "openPeer", "focusMessage", "playAudio", "restoreAudio"]),
                ("ui", ["confirm", "pass"]),
            ] {
                for name in names {
                    libraries.implementAction(library + "." + name) { [weak probe] args, _ in probe?.calls.append(Call(name, args)) }
                }
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("ChannelAdminUI/Sources/ChannelAdminUI/Loom/channel.eventlog.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
            runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: [
                "Telegram.ChannelEventLogController": "All Actions",
                "Channel.EventLogs.TitleSelected": "Selected Actions",
                "Group.EventLog.EmptyText": "No group events",
                "Channel.EventLog.EmptyText": "No channel events",
                "Channel.EventLog.Alert.Header": "What is the event log?",
                "Channel.EventLog.Alert.Info": "The last 48 hours",
                "Chat.SensitiveContent": "18+",
                "Chat.SensitiveContent.Confirm": "View sensitive media?",
                "Chat.SensitiveContent.Confirm.Ok": "View Anyway",
            ]), initialState: ["isGroup": .bool(group), "peerTitle": .string("Test chat")], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(_ status: String, rows: [Int] = [], olderCursor: Int? = nil) {
            probe.history?(.record([
                "status": .string(status),
                "rows": .list(rows.map(Value.int)),
                "olderCursor": olderCursor.map(Value.int) ?? .null,
            ]))
            _ = runtime.flush()
            for list in elements({ $0.isLazy }) {
                for index in 0..<list.rowCount { runtime.realize(list, row: index) }
            }
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: Value...) {
            _ = runtime.handle(name, args)
            _ = runtime.flush()
        }

        func elements(_ match: (Element) -> Bool) -> [Element] {
            var matches: [Element] = []
            func visit(_ element: Element) {
                if match(element) { matches.append(element) }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return matches
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(elements { $0.style.id == id }.first)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        var barStatus: String? {
            guard let key = runtime.value(of: "barStatus")?.asString else { return nil }
            return runtime.environment?.localized(key)
        }

        var texts: [String] { elements { $0.kind == .text }.map(\.style.text) }
    }

    func testHistoryStatesAndPaging() throws {
        let screen = try Harness()
        screen.send("appear")
        XCTAssertEqual(screen.calls, [Call("request", [.string(""), .null])])
        XCTAssertEqual(screen.elements { $0.style.id == "loading" }.count, 1)
        XCTAssertEqual(screen.elements { $0.anchorsBottom }.count, 1)
        screen.update("empty")
        XCTAssertTrue(screen.texts.contains("No group events"))
        let channel = try Harness(group: false)
        channel.update("empty")
        XCTAssertTrue(channel.texts.contains("No channel events"))

        screen.update("history", rows: [1, 2, 3, 4, 5], olderCursor: 50)
        XCTAssertEqual(screen.elements { $0.kind == .media }.map(\.style.image), (1...5).map { "chat:\($0)" })
        XCTAssertEqual(screen.calls.count, 1)
        let visible = try XCTUnwrap(screen.elements { $0.style.id == "event_2" }.first)
        screen.runtime.set("offset", .int(0))
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.calls.last, Call("older", [.int(50)]))
        screen.update("history", rows: [6, 1, 2, 3, 4, 5], olderCursor: 50)
        XCTAssertTrue(screen.elements { $0.style.id == "event_2" }.first === visible)
        XCTAssertEqual(screen.calls.filter { $0.name == "older" }.count, 1)
        screen.update("history", rows: [6, 1, 2, 3, 4, 5], olderCursor: 40)
        XCTAssertEqual(screen.calls.last, Call("older", [.int(40)]))
        XCTAssertEqual(screen.calls.filter { $0.name == "older" }.count, 2)
        screen.update("history", rows: [7, 6, 1, 2, 3, 4, 5])
        screen.runtime.set("offset", .int(100))
        _ = screen.runtime.flush()
        screen.runtime.set("offset", .int(0))
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.calls.filter { $0.name == "older" }.count, 2)
    }

    func testDrawnHistoryOwnsPaging() throws {
        let screen = try Harness()
        screen.runtime.set("drawn", .bool(true))
        screen.runtime.set("offset", .int(0))
        screen.update("history", rows: [1], olderCursor: 50)
        XCTAssertEqual(screen.elements { $0.style.id == "history" }.count, 1)
        XCTAssertFalse(screen.calls.contains { $0.name == "older" })
    }

    func testSearchBarKeyboardAndQueryReset() throws {
        let screen = try Harness()
        screen.send("rightButton")
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(true))
        screen.send("search", .string("weekend"))
        screen.send("search", .string("weekend"))
        XCTAssertEqual(screen.calls, [Call("latest"), Call("request", [.string("weekend"), .null])])
        screen.send("key", .string("escape"))
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(screen.runtime.value(of: "query"), .string(""))
        XCTAssertEqual(Array(screen.calls.suffix(2)), [Call("latest"), Call("request", [.string(""), .null])])
        screen.send("key", .string("escape"))
        XCTAssertEqual(screen.calls.last, Call("pass"))
        screen.send("key", .string("search"))
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(true))
        screen.send("key", .string("search"))
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(false))
        screen.send("key", .string("search"))
        XCTAssertEqual(screen.runtime.value(of: "searchButton"), .record(["image": .string("icon.pipClose")]))
        screen.runtime.set("searching", .bool(false))
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.runtime.value(of: "searchButton"), .record(["image": .string("icon.chatSearch")]))
        screen.send("key", .string("return"))
        XCTAssertEqual(screen.calls.last, Call("pass"))
    }

    func testInfoFilterCancellationAndAppliedSelection() throws {
        let screen = try Harness()
        XCTAssertEqual(screen.barStatus, "All Actions")
        try screen.tap("info")
        XCTAssertEqual(screen.calls, [Call("showInfo", [.string("What is the event log?"), .string("The last 48 hours")])])
        screen.send("search", .string("weekend"))
        try screen.tap("filters")
        XCTAssertEqual(screen.calls.last, Call("openFilters", [.null]))
        XCTAssertEqual(screen.runtime.value(of: "selection"), .null)
        let selection: Value = .record([
            "events": .list([.string("pinnedMessages")]),
            "excludedAdmins": .list([.string("1")]),
            "allAdmins": .list([.string("1"), .string("2")]),
            "expanded": .list([.string("admins")]),
            "full": .bool(false),
        ])
        screen.send("filtersApplied", selection)
        XCTAssertEqual(Array(screen.calls.suffix(2)), [Call("latest"), Call("request", [.string("weekend"), selection])])
        XCTAssertEqual(screen.barStatus, "Selected Actions")
        try screen.tap("filters")
        XCTAssertEqual(screen.calls.last, Call("openFilters", [selection]))
        let all: Value = .record(["full": .bool(true)])
        screen.send("filtersApplied", all)
        XCTAssertEqual(Array(screen.calls.suffix(2)), [Call("latest"), Call("request", [.string("weekend"), all])])
        XCTAssertEqual(screen.barStatus, "All Actions")
    }

    func testDeletionToggleAndMediaConfirmation() throws {
        let screen = try Harness()
        screen.send("toggleDeletion", .string("group"))
        XCTAssertEqual(screen.calls.last, Call("revealRows", [.list([.string("group")]), .list([])]))
        screen.send("toggleDeletion", .string("group"))
        XCTAssertEqual(screen.calls.last, Call("revealRows", [.list([]), .list([])]))
        screen.send("requestMedia", .string("normal"), .string("reveal"))
        XCTAssertEqual(screen.calls.last, Call("revealRows", [.list([]), .list([.string("normal")])]))
        screen.send("requestMedia", .string("sensitive"), .string("confirm"))
        XCTAssertEqual(screen.calls.last, Call("confirm", [.string("confirmMedia"), .string("18+"), .string("View sensitive media?"), .string("View Anyway")]))
        XCTAssertEqual(screen.runtime.value(of: "unhidden"), .list([.string("normal")]))
        screen.send("confirmMedia")
        XCTAssertEqual(screen.calls.last, Call("revealRows", [.list([]), .list([.string("normal"), .string("sensitive")])]))
        let calls = screen.calls
        screen.send("confirmMedia")
        XCTAssertEqual(screen.calls, calls)
        screen.send("requestMedia", .string("age"), .string("verify"))
        XCTAssertEqual(screen.calls.last, Call("verifyAge"))
        XCTAssertEqual(screen.runtime.value(of: "unhidden"), .list([.string("normal"), .string("sensitive")]))
    }

    func testHostedRowNavigationAndPlayback() throws {
        let screen = try Harness()
        screen.send("openPeer", .string("9007199254740993"))
        screen.send("focusMessage", .int(1))
        screen.send("playAudio")
        screen.send("willAppear")
        XCTAssertEqual(screen.calls, [
            Call("openPeer", [.string("9007199254740993")]),
            Call("focusMessage", [.int(1)]),
            Call("playAudio"),
            Call("restoreAudio"),
        ])
    }
}
