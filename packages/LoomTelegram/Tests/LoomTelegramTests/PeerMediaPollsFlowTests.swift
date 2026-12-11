import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-045), PeerMediaPollsController.swift at 76d59a3338^:
// - L153-155, L365-366: analytics origin from the peer and the inherited context, screen peer_info.media.polls (meta analytics; library sets screen.analyticsContext)
// - L172-174, L277, L283: history of .peer(peerId) with tag .polls in 100-message windows from the upper bound (library)
// - L116-119: loading row with the VoiceOver.Common.Loading label: asserted (polls_loading, accessibilityLabel)
// - L120-130, L303: poll rows newest first between section gaps, hosted chat rows: asserted (chat:9, chat:7, kind .media)
// - L374, L419-421: empty history shows the empty chat placeholder: asserted (polls_empty, Chat.EmptyChat)
// - L376-412: scrolling to the end loads older, to the top loads newer, not while loading: asserted (page older/newer, none while loading)
// - L199-204: choosing options keeps a pending selection without a server call: asserted (vote submit false)
// - L205-211: submit sends requestMessageSelectPollOption; empty options retract under showModalProgress: asserted dispatch (vote submit true, empty options), server call in PeerMediaPollsLoomLibrary.vote
// - L212-245: a successful vote clears the pending state, refreshes the row, plays doAfterAnswer and the haptic (library voteFeedback)
// - L246-252: a failed vote shows the UnknownError alert and clears the pending state: asserted (ui.info UnknownError)
// - L256-258: closing a poll sends requestClosePoll: asserted dispatch (close)
// - L259-265: revealing hidden media in a row: asserted dispatch (reveal)
// - L178-189: openInfo / openInfoWithAnalytics open the chat or the peer info (library ChatInteraction)
// - L190-198: focusMessageId pushes ChatAdditionController with a restricted analytics origin (library ChatInteraction)
// - L286, L313-321: app appearance with the profile theme (sharedMediaAppearance) (library)
// - L323-328: the peer view updates the chat interaction's main peer (library)
// - L371-372: cross-row text selection with ChatSelectText (library, E-146)
// - L437-441: teardown disposes requests and cleans the chat interaction: asserted (source cancelled); deinit in the library

final class PeerMediaPollsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the peer's poll messages (history tag .polls, 100-message windows) are shown newest first as hosted chat rows, with a loading state first and the empty state when there are none: testHistoryAndHostedPollActions (polls_loading, chat:9 then chat:7, polls_empty)",
        "scrolling to the end loads older polls and scrolling back to the top loads newer ones, never while a page is loading: testHistoryAndHostedPollActions (page older/newer, none while loading)",
        "choosing options updates the poll without sending; submitting votes (requestMessageSelectPollOption), an empty submit retracts the vote: testHistoryAndHostedPollActions (vote with submit false/true and empty options)",
        "a failed vote shows the unknown-error alert: testHistoryAndHostedPollActions (ui.info UnknownError)",
        "closing a poll (requestClosePoll) and revealing hidden media in a row: testHistoryAndHostedPollActions (close, reveal)",
        "rows keep their identity across pages and drop when they leave the window: testHistoryAndHostedPollActions",
        "opening a peer, a chat or a quoted message, cross-row text selection (ChatSelectText over LoomChatRows, E-146) and vote haptics run in the hosted chat rows (PeerMediaPollsLoomLibrary), not in the document",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.polls.loom"), encoding: .utf8)
    }

    private func data(rows: [Value]? = [], bubbled: Bool = false, embeddedInProfile: Bool = false) -> Value {
        .record([
            "ready": .bool(true),
            "rows": rows.map(Value.list) ?? .null,
            "bubbled": .bool(bubbled),
            "embeddedInProfile": .bool(embeddedInProfile),
        ])
    }

    private func element(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    func testHistoryAndHostedPollActions() throws {
        let libraries = LoomTelegramLibraries.registry()
        var publish: ((Value) -> Void)?
        var cancelled = false
        libraries.implementSource("peerMediaPolls.state") { _, _, update in
            publish = update
            update(self.data(rows: nil))
            return { cancelled = true }
        }
        var actions: [String] = []
        var arguments: [[Value]] = []
        for action in ["peerMediaPolls.page", "peerMediaPolls.vote", "peerMediaPolls.close", "peerMediaPolls.reveal", "ui.info"] {
            libraries.implementAction(action) { args, _ in
                actions.append(action)
                arguments.append(args)
            }
        }

        let document = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertNotNil(element("polls_loading", in: runtime.root))
        XCTAssertEqual(element("polls_loading", in: runtime.root)?.style.accessibilityLabel, "VoiceOver.Common.Loading")
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("pollsScrollTop"))
        XCTAssertTrue(actions.isEmpty)

        let update = try XCTUnwrap(publish)
        let history = data(rows: [.int(9), .int(7)], bubbled: true)
        update(history)
        _ = runtime.flush()
        XCTAssertNil(element("polls_loading", in: runtime.root))
        let newest = try XCTUnwrap(element("polls_entry_9", in: runtime.root))
        let older = try XCTUnwrap(element("polls_entry_7", in: runtime.root))
        XCTAssertEqual(newest.style.image, "chat:9")
        XCTAssertEqual(older.style.image, "chat:7")
        XCTAssertEqual(newest.kind, .media)
        XCTAssertEqual(older.kind, .media)

        func tapHostedRow(_ id: String, event: String, arguments: [Value] = []) throws {
            let row = try XCTUnwrap(element(id, in: runtime.root))
            let key = try XCTUnwrap(Int(row.style.image.dropFirst("chat:".count)))
            XCTAssertTrue(runtime.handle(event, [.int(key)] + arguments))
        }

        let selection: Value = .list([.string("AQ=="), .string("Ag==")])
        try tapHostedRow("polls_entry_9", event: "pollsVote", arguments: [selection, .bool(false)])
        try tapHostedRow("polls_entry_9", event: "pollsVote", arguments: [selection, .bool(true)])
        try tapHostedRow("polls_entry_9", event: "pollsVote", arguments: [.list([]), .bool(true)])
        try tapHostedRow("polls_entry_7", event: "pollsClose")
        try tapHostedRow("polls_entry_7", event: "pollsReveal")
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("pollsScrollTop"))
        XCTAssertTrue(runtime.handle("pollsVoteFailed"))
        XCTAssertEqual(actions, [
            "peerMediaPolls.vote", "peerMediaPolls.vote", "peerMediaPolls.vote", "peerMediaPolls.close",
            "peerMediaPolls.reveal", "peerMediaPolls.page", "peerMediaPolls.page", "ui.info",
        ])
        XCTAssertEqual(arguments, [
            [.int(9), selection, .bool(false)], [.int(9), selection, .bool(true)], [.int(9), .list([]), .bool(true)],
            [.int(7)], [.int(7)], [.string("older")], [.string("newer")], [.string("UnknownError")],
        ])
        XCTAssertEqual(runtime.value(of: "data"), history)

        let withWallpaper = runtime.root.subtreeCount
        update(data(rows: [.int(9), .int(7)], bubbled: true, embeddedInProfile: true))
        _ = runtime.flush()
        let embedded = runtime.root.subtreeCount
        XCTAssertLessThan(embedded, withWallpaper)
        let olderPage = data(rows: [.int(7), .int(4)])
        update(olderPage)
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.subtreeCount, embedded)
        XCTAssertTrue(element("polls_entry_7", in: runtime.root) === older)
        XCTAssertNil(element("polls_entry_9", in: runtime.root))
        XCTAssertNotNil(element("polls_entry_4", in: runtime.root))

        let empty = data()
        update(empty)
        _ = runtime.flush()
        XCTAssertNil(element("polls_entry_7", in: runtime.root))
        XCTAssertNotNil(element("polls_empty", in: runtime.root))
        var emptyText = false
        runtime.root.forEachDescendant { if $0.style.text == "Chat.EmptyChat" { emptyText = true } }
        XCTAssertTrue(emptyText)
        XCTAssertEqual(runtime.value(of: "data"), empty)
        runtime.stopSources()
        XCTAssertTrue(cancelled)
    }
}
