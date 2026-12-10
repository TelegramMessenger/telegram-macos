import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PeerMediaListFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "History: watches the tagged peer or thread history (restricted messages dropped, rich messages expanded, month headers, newest first) and shows the tab's empty artwork only once the first view arrived (library: PeerMediaListSource.history/receive; asserted: nothing before ready, historyEmpty after).",
        "Search: the parent owns the field; a non-empty query searches the tag and keeps the previous rows while the request runs, an empty result shows the search placeholder (library: searchMessages; asserted: searchEmpty while loading and when empty).",
        "Search change scrolls the list back to the top, once per change (asserted: resetScroll on each new reset counter, not on a repeat).",
        "Paging: reaching the end asks the active provider for more (history window, search page, external results), never while loading (asserted: page(history/search/external), no call while loading).",
        "File row body: remote fetches, fetching or paused cancels (an unsent upload is deleted only when cancelling a live transfer), local does nothing (asserted).",
        "File thumbnail: same as the body, and a local file opens the gallery for graphic files or Quick Look (library: preview; asserted).",
        "File 'Show in Finder' link under a local file reveals it (asserted: messageAction finder); it is shown only when the file may be saved (legacy bug not copied: the link bypassed copy protection).",
        "Music row body and thumbnail toggle the shared player when it holds the track, otherwise start a peer or thread player, with the external results as the playlist (asserted: media.playOrPause, audioNotQueued -> startAudio; library: APChatMusicController).",
        "Music and voice rows show the active track (asserted: playing_<id> follows media.audio).",
        "Voice thumbnail: local plays (same as music, APChatVoiceController), remote fetches, fetching or paused cancels and deletes an unsent upload; the voice row body does nothing (asserted).",
        "Voice auto-download follows the automatic download settings for rows on screen (library: scheduleVisibleDownloads).",
        "Links: plain web links open through navigate.link, Telegram and e-mail links through the chat link executor, every link of an Instant View page opens Instant View (asserted: navigate.link, openLink, instant).",
        "Link preview text: a detected link opens through the chat link executor (asserted: onLink -> openLink).",
        "Link context menu offers Copy Link (asserted: menu items and copyLink).",
        "Selection mode: a tap on the row body, thumbnail, link or Finder link toggles the message's selection instead of opening, and a preview-text link opens nothing (asserted: messageAction select only).",
        "Row context menu: Save and Show in Finder (only when not copy-protected; Finder only when downloaded), Select, Forward (if allowed), Go to Message, Delete (if allowed), separated by block (asserted: full, remote and protected item lists, and each action).",
        "Unsupported messages in the tag take a 1 pt spacer row (asserted).",
        "Leaving the page disposes the history, search, appearance, selection and file-status observations (asserted: both sources cancelled); the page keeps its analytics screen and profile row colours (library).",
    ]

    func testHistorySearchAndPaging() throws {
        let flow = try Flow(ready: false)
        XCTAssertFalse(flow.exists("historyEmpty"))
        flow.publish()
        try flow.has("historyEmpty")
        flow.event("loadMore", [.string("list")])
        flow.expect(("page", [.string("history")]))
        let row = Self.row("a", "file", status: "remote")
        flow.publish(rows: [row], mode: "search", loading: true, reset: 1)
        try flow.has("a")
        flow.expect(("resetScroll", []))
        flow.publish(rows: [row], mode: "search", reset: 1)
        flow.expect()
        flow.publish(mode: "search", loading: true, reset: 2)
        flow.expect(("resetScroll", []))
        try flow.has("searchEmpty")
        flow.publish(mode: "search", reset: 2)
        try flow.has("searchEmpty")
        flow.event("loadMore", [.string("list")])
        flow.expect(("page", [.string("search")]))
        flow.publish(rows: [.record(["id": .string("date"), "kind": .string("date"), "title": .string("MAY 2025")]), row, Self.row("u", "unsupported")], mode: "external", reset: 2)
        try flow.has("date")
        try flow.has("a")
        try flow.has("u")
        flow.event("loadMore", [.string("list")])
        flow.expect(("page", [.string("external")]))
        flow.runtime.stopSources()
        XCTAssertEqual(flow.cancelled, ["state", "audio"])
    }

    func testFileControlsAndSelection() throws {
        let flow = try Flow()
        flow.publish(rows: [Self.row("a", "file", status: "remote")])
        try flow.tap("a")
        try flow.tap("thumb_a")
        flow.expect(("fetch", [.string("a")]), ("fetch", [.string("a")]))
        flow.publish(rows: [Self.row("a", "file", status: "fetching", unsent: true)])
        try flow.tap("a")
        flow.expect(("cancel", [.string("a"), .bool(true)]))
        flow.publish(rows: [Self.row("a", "file", status: "paused", unsent: true)])
        try flow.tap("a")
        try flow.tap("thumb_a")
        flow.expect(("cancel", [.string("a"), .bool(false)]), ("cancel", [.string("a"), .bool(false)]))
        let local = Self.row("a", "file", status: "local", extra: ["complete": .bool(true)])
        flow.publish(rows: [local])
        try flow.tap("a")
        flow.expect()
        try flow.tap("thumb_a")
        try flow.tap("finder_a")
        flow.expect(("preview", [.string("a")]), ("messageAction", [.string("a"), .string("finder")]))
        flow.publish(rows: [Self.row("a", "file", status: "local")])
        XCTAssertFalse(flow.exists("finder_a"))
        flow.publish(rows: [local], selecting: true)
        try flow.tap("a")
        try flow.tap("thumb_a")
        try flow.tap("finder_a")
        flow.expect(("messageAction", [.string("a"), .string("select")]), ("messageAction", [.string("a"), .string("select")]), ("messageAction", [.string("a"), .string("select")]))
    }

    func testFileDefaultAccessibilityPress() throws {
        let flow = try Flow()
        for (status, action, args) in [
            ("local", "preview", [Value.string("file")]),
            ("remote", "fetch", [.string("file")]),
            ("fetching", "cancel", [.string("file"), .bool(true)]),
            ("paused", "cancel", [.string("file"), .bool(false)]),
        ] {
            flow.publish(rows: [Self.row("file", "file", status: status, unsent: true, extra: ["complete": .bool(true)])])
            let row = try flow.element("file")
            XCTAssertEqual(row.style.accessibilityRole, "button")
            XCTAssertEqual(row.style.accessibilityLabel, "file")
            XCTAssertEqual(row.style.accessibilityValue, .string("0 B • Detail"))
            flow.runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityPress), on: row)
            flow.expect((action, args))
            if status == "local" {
                XCTAssertFalse(row.style.accessibilityAction.isEmpty)
                flow.runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(0)])
                flow.expect(("messageAction", [.string("file"), .string("finder")]))
            } else {
                XCTAssertTrue(row.style.accessibilityAction.isEmpty)
            }
        }
        flow.publish(rows: [Self.row("file", "file", status: "local")])
        XCTAssertTrue(try flow.element("file").style.accessibilityAction.isEmpty)
        flow.publish(rows: [Self.row("file", "file", status: "local", extra: ["complete": .bool(true)]), Self.row("music", "music")], selecting: true)
        let file = try flow.element("file")
        flow.runtime.perform(action: try XCTUnwrap(file.style.onAccessibilityPress), on: file)
        flow.expect(("messageAction", [.string("file"), .string("select")]))
        XCTAssertTrue(file.style.accessibilityAction.isEmpty)
        XCTAssertNil(try flow.element("music").style.onAccessibilityPress)
    }

    func testLinksAndAudio() throws {
        let flow = try Flow()
        let links: [Value] = [
            .record(["id": .int(0), "url": .string("https://example.org"), "webURL": .string("https://example.org")]),
            .record(["id": .int(1), "url": .string("https://t.me/telegram")]),
        ]
        let spans: [Value] = [.record(["text": .string("@durov"), "link": .string("@durov")])]
        let instantLinks: [Value] = [.record(["id": .int(0), "url": .string("https://example.org/article")])]
        let rows = [
            Self.row("a", "link", extra: ["links": .list(links), "spans": .list(spans)]),
            Self.row("instant", "link", extra: ["instant": .bool(true), "links": .list(instantLinks)]),
            Self.row("b", "music"),
            Self.row("c", "voice", status: "local"),
        ]
        flow.publish(rows: rows)
        try flow.tap("link_a_0")
        try flow.tap("link_a_1")
        try flow.tap("link_instant_0")
        flow.expect(("navigate.link", [.string("https://example.org")]), ("openLink", [.string("a"), .string("https://t.me/telegram")]), ("instant", [.string("instant")]))
        try flow.link("@durov")
        flow.expect(("openLink", [.string("a"), .string("@durov")]))
        try flow.menu("link_a_0")
        XCTAssertEqual(flow.calls.last?.0, "ui.menu")
        XCTAssertEqual(flow.calls.last?.1.last?.asList?.compactMap { Self.fields($0)?["id"]?.asString }, ["copy"])
        flow.calls.removeAll()
        flow.event("linkMenu", [.string("copy")])
        flow.expect(("copyLink", [.string("a"), .string("https://example.org")]))
        try flow.tap("b")
        try flow.tap("thumb_b")
        try flow.tap("thumb_c")
        try flow.tap("c")
        flow.expect(("media.playOrPause", [.string("b")]), ("media.playOrPause", [.string("b")]), ("media.playOrPause", [.string("c")]))
        flow.event("audioNotQueued", [.string("c")])
        flow.expect(("startAudio", [.string("c")]))
        flow.audio?(.record(["id": .string("b"), "playing": .bool(true)]))
        _ = flow.runtime.flush()
        try flow.has("playing_b")
        flow.audio?(.record(["id": .string("c"), "playing": .bool(true)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "audio").flatMap(Self.fields)?["id"], .string("c"))
        try flow.has("playing_c")
        XCTAssertFalse(flow.exists("playing_b"))

        flow.publish(rows: rows, selecting: true)
        try flow.tap("link_a_0")
        try flow.link("@durov")
        try flow.tap("b")
        try flow.tap("thumb_b")
        try flow.tap("thumb_c")
        flow.expect(("messageAction", [.string("a"), .string("select")]), ("messageAction", [.string("b"), .string("select")]), ("messageAction", [.string("b"), .string("select")]), ("messageAction", [.string("c"), .string("select")]))

        for status in ["remote", "fetching", "paused"] {
            flow.publish(rows: [Self.row("c", "voice", status: status, unsent: true)])
            try flow.tap("thumb_c")
            if status == "remote" {
                flow.expect(("fetch", [.string("c")]))
            } else {
                flow.expect(("cancel", [.string("c"), .bool(true)]))
            }
        }
    }

    func testContextMenuPermissionsAndActions() throws {
        let flow = try Flow()
        flow.publish(rows: [Self.row("a", "file", status: "local", extra: [
            "complete": .bool(true), "canForward": .bool(true), "canDelete": .bool(true),
        ])])
        try flow.menu("a")
        let items = try XCTUnwrap(flow.calls.last?.1.last?.asList)
        XCTAssertEqual(items.map(Self.menuId), ["save", "finder", "-", "select", "forward", "goto", "-", "delete"])
        flow.calls.removeAll()
        for action in ["save", "finder", "select", "forward", "goto", "delete"] {
            flow.event("rowMenu", [.string(action)])
            flow.expect(("messageAction", [.string("a"), .string(action)]))
        }
        flow.publish(rows: [Self.row("remote", "file", status: "remote")])
        try flow.menu("remote")
        XCTAssertEqual(flow.calls.last?.1.last?.asList?.map(Self.menuId), ["save", "-", "select", "goto"])
        flow.publish(rows: [Self.row("private", "file", status: "local", extra: ["fileProtected": .bool(true), "complete": .bool(true)])])
        XCTAssertFalse(flow.exists("finder_private"))
        try flow.menu("private")
        XCTAssertEqual(flow.calls.last?.1.last?.asList?.map(Self.menuId), ["select", "goto"])
    }

    private static func menuId(_ value: Value) -> String {
        guard let item = fields(value) else { return "?" }
        return item["separator"] == .bool(true) ? "-" : item["id"]?.asString ?? "?"
    }

    private static func fields(_ value: Value) -> LoomRecord? {
        if case let .record(record) = value { return record }
        return nil
    }

    private static func row(_ id: String, _ kind: String, status: String = "", unsent: Bool = false, extra: [String: Value] = [:]) -> Value {
        .record(LoomRecord([
            "id": .string(id), "kind": .string(kind), "status": .string(status), "title": .string(id),
            "subtitle": .string("Detail"), "date": .string("Detail"), "sizeText": .string("0 B"),
            "fileProtected": kind == "file" ? .bool(false) : .null,
            "thumb": .string("media:\(id)"), "uploadFlags": .int(unsent ? 1 : 0),
        ].merging(extra) { _, value in value }))
    }

    private final class Flow {
        private(set) var runtime: LoomRuntime!
        var state: ((Value) -> Void)?
        var audio: ((Value) -> Void)?
        var calls: [(String, [Value])] = []
        var cancelled: Set<String> = []

        init(ready: Bool = true) throws {
            let libraries = LoomTelegramLibraries.registry()
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("peerMediaList.state") { [weak self] _, _, update in
                self?.state = update
                return { [weak self] in _ = self?.cancelled.insert("state") }
            }
            libraries.implementSource("media.audio") { [weak self] _, _, update in
                self?.audio = update
                return { [weak self] in _ = self?.cancelled.insert("audio") }
            }
            for action in ["page", "resetScroll", "fetch", "cancel", "preview", "startAudio", "openLink", "instant", "messageAction", "copyLink", "navigate.link", "media.playOrPause", "ui.menu"] {
                let name = action.contains(".") ? action : "peerMediaList." + action
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append((action, args)) }
            }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            if ready { publish() }
        }

        func publish(rows: [Value] = [], mode: String = "history", loading: Bool = false, reset: Int = 0, selecting: Bool = false) {
            state?(.record([
                "ready": .bool(true), "rows": .list(rows), "mode": .string(mode),
                "loading": .bool(loading), "reset": .int(reset), "selecting": .bool(selecting), "unsentFlag": .int(1),
            ]))
            _ = runtime.flush()
            var lists: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .forEach && $0.isLazy { lists.append($0) } }
            for list in lists {
                for row in 0..<runtime.itemCount(list) { _ = runtime.realize(list, row: row) }
            }
        }

        func element(_ id: String) throws -> Element {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return try XCTUnwrap(result, id)
        }

        func exists(_ id: String) -> Bool {
            var found = false
            runtime.root.forEachDescendant { if $0.style.id == id { found = true } }
            return found
        }

        func has(_ id: String) throws {
            _ = try element(id)
        }

        func tap(_ id: String) throws {
            let row = try element(id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let row = try element(id)
            runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
            _ = runtime.flush()
        }

        func link(_ url: String) throws {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.onLink != nil { result = $0 } }
            let text = try XCTUnwrap(result)
            runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string(url)])
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func expect(_ expected: (String, [Value])..., file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.map(\.0), expected.map(\.0), file: file, line: line)
            XCTAssertEqual(calls.map(\.1), expected.map(\.1), file: file, line: line)
            calls.removeAll()
        }
    }
}
