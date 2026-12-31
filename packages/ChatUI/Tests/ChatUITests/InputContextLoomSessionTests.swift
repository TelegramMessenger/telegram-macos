import ChatCore
import TelegramMedia
import LoomCompiler
@testable import ChatInputPanel
import TelegramCore
@testable import ChatUI
@testable import LockdownMode

final class InputContextLoomSessionTests: ChatUITestCase {
    private let bot = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))

    func testEntryEqualityRecordKeysAndMediaNaming() throws {
        let otherBot = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6))
        let switchPeer = try JSONDecoder().decode(ChatContextResultSwitchPeer.self, from: Data(#"{"text":"Open","startParam":"start"}"#.utf8))
        XCTAssertEqual(InputContextEntry.switchPeer(bot, switchPeer), .switchPeer(bot, switchPeer))
        XCTAssertNotEqual(InputContextEntry.switchPeer(bot, switchPeer), .switchPeer(otherBot, switchPeer))
        XCTAssertNotEqual(InputContextEntry.webView(botId: bot, text: "Open", url: "https://example.com"), .webView(botId: bot, text: "Open", url: "https://example.org"))
        XCTAssertEqual(InputContextEntry.setupQuickReplies, .setupQuickReplies)
        XCTAssertNotEqual(InputContextEntry.setupQuickReplies, .inlineRestricted(""))
        XCTAssertEqual(InputContextEntry.inlineRestricted("Restricted"), .inlineRestricted("Restricted"))
        XCTAssertNotEqual(InputContextEntry.inlineRestricted("Restricted"), .inlineRestricted("Blocked"))
        XCTAssertNotEqual(InputContextEntry.hashtag("news"), .hashtag("events"))

        let first = localTestFile(1, mime: "application/x-tgsticker", attributes: [])
        let second = localTestFile(2, mime: "application/x-tgsticker", attributes: [])
        let emoji = InputContextEntry.emoji(["🙂"], [first], true)
        XCTAssertEqual(emoji, .emoji(["🙂"], [first], true))
        XCTAssertNotEqual(emoji, .emoji(["🙃"], [first], true))
        XCTAssertNotEqual(emoji, .emoji(["🙂"], [second], true))
        XCTAssertNotEqual(emoji, .emoji(["🙂"], [first], false))

        let row = InputMediaContextRow(entries: [], results: [], sizes: [.init(width: 30, height: 40)])
        XCTAssertEqual(InputContextEntry.contextMediaResult(1, nil, row), .contextMediaResult(2, nil, row))
        XCTAssertNotEqual(InputContextEntry.contextMediaResult(1, nil, row), .contextMediaResult(1, nil, .init(entries: [], results: [], sizes: [])))

        let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: bot, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, text: "Hello")
        XCTAssertEqual(InputContextEntry.shortcut(.init(id: nil, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1)).identity, String("hello".hashValue))
        XCTAssertEqual(InputContextEntry.shortcut(.init(id: 42, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1)).identity, "42")
        XCTAssertEqual(InputContextEntry.message(message), .message(message))

        let name = InputContextLoomMedia.name("-1000:3", revision: -42)
        XCTAssertEqual(InputContextLoomMedia.key(name), "-1000:3")
        XCTAssertNotEqual(name, InputContextLoomMedia.name("-1000:3", revision: 7))
        XCTAssertNil(InputContextLoomMedia.key("inputContextClue:5:0"))
        XCTAssertNil(InputContextLoomMedia.key("inputContext:hash"))
        XCTAssertEqual(InputContextLoomMedia.key(InputContextLoomMedia.widgetName("-1000")), "-1000")
        XCTAssertNotEqual(InputContextLoomMedia.widgetName("-1000"), InputContextLoomMedia.name("-1000"))

        XCTAssertEqual(InputContextLoomMedia.frameSourceKey("frames:k42:loop"), "k42")
        XCTAssertNil(InputContextLoomMedia.frameSourceKey("frames::loop"))
        XCTAssertNil(InputContextLoomMedia.frameSourceKey("inputContextMedia:-5:0@0"))
        XCTAssertNil(InputContextLoomMedia.key("frames:k42:loop"))
    }

    func testPlacementScrollAndPaginationAcrossSearchAndInline() {
        let s1 = InputContextLoomMedia(chatInteraction: nil)
        let rows = makeRows(count: 6, height: 40, rendering: s1)
        s1.didScroll(y: 20, rect: scrollRect(offset: 20, documentHeight: 240))
        var notifications = 0
        s1.onScroll = { notifications += 1 }
        _ = s1.prepare(rows, result: nil)
        s1.didScroll(y: 10, rect: scrollRect(offset: 10, documentHeight: 240))
        s1.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 120))
        XCTAssertEqual(notifications, 0)
        s1.finishPlacement(); s1.finishPlacement()
        XCTAssertEqual(notifications, 1)

        _ = s1.prepare(makeRows(count: 4, height: 42, rendering: s1), result: nil)
        s1.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 168))
        s1.finishPlacement()
        XCTAssertEqual(notifications, 1)

        XCTAssertTrue(s1.prepare(makeRows(count: 10, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: false))
        s1.finishPlacement()
        XCTAssertFalse(s1.prepare(makeRows(count: 20, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: true))
        s1.finishPlacement()
        XCTAssertTrue(s1.prepare(makeRows(count: 20, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: false))

        for kind in ["searchMessages", "inline"] {
            let session = InputContextLoomMedia(chatInteraction: nil)
            var calls: [String] = []
            let load = { calls.append("loadMore") }
            session.onScroll = { calls.append("didScroll") }
            let result: ChatPresentationInputQueryResult? = kind == "searchMessages" ? .searchMessages(([], nil, { _ in load() }), [], "query") : nil
            _ = session.prepare(makeRows(count: 100, height: 44, rendering: session), result: result, loadInlinePage: kind == "inline" ? load : nil)
            session.finishPlacement()
            session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
            session.didScroll(y: 3433, rect: scrollRect(offset: 3433), allowsPagination: false)
            XCTAssertEqual(calls, ["didScroll", "didScroll"], kind)
            calls.removeAll()
            session.didScroll(y: 3434, rect: scrollRect(offset: 3434))
            XCTAssertEqual(calls, ["loadMore", "didScroll"], kind)
            calls.removeAll()
            session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
            session.didScroll(y: 3434, rect: scrollRect(offset: 3434))
            XCTAssertEqual(calls, ["didScroll", "didScroll"], kind)
        }
    }

    func testRecordCacheReuseAndWidgetLockdownBoundaries() {
        let cache = InputContextLoomRecordCache()
        var built: [String] = []
        let build: (InputContextEntry, String, CGFloat?, Int64?) -> InputContextLoomRecordCache.Record? = { _, id, _, rev in
            built.append(id)
            return .init(value: .list([.string(id), .int(Int(rev ?? 0))]), peer: nil, widget: true)
        }
        let tags: [InputContextEntry] = [.hashtag("one"), .quickSearchHashtag("two", nil)]
        let first = cache.rows(tags, kind: "hashtags", build: build)
        XCTAssertEqual(built.count, 2); built.removeAll()
        XCTAssertEqual(cache.rows(tags, kind: "hashtags", build: build).value, first.value)
        XCTAssertTrue(built.isEmpty)
        let changed: [InputContextEntry] = [.hashtag("one"), .quickSearchHashtag("new", nil), .hashtag("inserted")]
        _ = cache.rows(changed, kind: "hashtags", build: build)
        XCTAssertEqual(built, changed.dropFirst().map(\.identity))

        built.removeAll()
        let stickers = InputMediaStickersRow(entries: [], results: [], sizes: [], maxCount: 3)
        let st1 = cache.rows([.sticker(stickers)], kind: "stickers", build: build)
        XCTAssertEqual(cache.rows([.sticker(stickers)], kind: "stickers", build: build).value, st1.value)
        XCTAssertEqual(built.count, 1)

        let w1 = widgetResult(id: "first"), w2 = widgetResult(id: "second")
        let col = ChatContextResultCollection(botId: bot, peerId: bot, query: "q", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list, switchPeer: nil, webView: nil, results: [w1, w2], cacheTimeout: 0)
        built.removeAll()
        let wInit = cache.rows([.contextResult(col, w1, 7), .contextResult(col, w2, 8)], kind: "inline", allowsWidgets: true, build: build)
        let wIds = built; built.removeAll()
        let repeated: [InputContextEntry] = [.contextResult(col, w1, 9), .contextResult(col, w2, 10)]
        XCTAssertEqual(cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build).value, wInit.value)
        XCTAssertTrue(built.isEmpty)
        cache.widgetHeights.set(160, for: InputContextLoomWidgetHeights.key(col, w2))
        XCTAssertEqual(cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build).value, wInit.value)
        XCTAssertEqual(built, Array(wIds.suffix(1)))

        let suite = "InputContextLoomLockdown-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer { defaults.removePersistentDomain(forName: suite); LockdownMode.defaults = previous }

        let session = InputContextLoomMedia(chatInteraction: nil, widgetHeights: cache.widgetHeights)
        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: ["7": .contextResult(col, w1, 7)], peers: [], widgetIds: ["7"]), result: nil)
        XCTAssertNotNil(session.widget(for: "7", result: w1))
        XCTAssertNil(session.widget(for: "8", result: w1))
        session.widgetReported("7", height: 180)
        let key = InputContextLoomWidgetHeights.key(col, w1)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)
        cache.clear()
        XCTAssertEqual(cache.widgetHeights.height(key), 180)

        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(InputContextEntry.allowsWidgets)
        XCTAssertNil(session.widget(for: "7", result: w1))
        session.widgetReported("7", height: 40)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)
        LockdownMode.isEnabled = false

        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: [:], peers: []), result: nil)
        XCTAssertNil(session.widget(for: "7", result: w1))
        session.clear()
        XCTAssertNil(cache.widgetHeights.height(key))
    }

    private func widgetResult(id: String = "w") -> ChatContextResult {
        .externalReference(.init(queryId: 1, id: id, type: "article", title: "Widget", description: nil, url: nil, content: nil, thumbnail: nil, message: .widget(media: TelegramMediaWidget(width: 300, height: 0, payload: Data()), caption: "", entities: nil, replyMarkup: nil)))
    }

    private var renderedViews: [LoomView] = []

    private func makeRows(count: Int, height: CGFloat, rendering session: InputContextLoomMedia) -> InputContextLoomRows {
        if let view = try? LoomView(document: LoomCompiler.compile("state paginationHeights = []\nSpacer()"), frame: NSRect(x: 0, y: 0, width: 400, height: 400)) {
            view.runtime.set("paginationHeights", .list(Array(repeating: .double(Double(height)), count: count)))
            session.view = view
            renderedViews.append(view)
        }
        return .init(value: .list([]), kind: "searchMessages", entries: [:], peers: [])
    }

    private func scrollRect(offset: CGFloat, documentHeight: CGFloat = 4400) -> CGRect {
        CGRect(x: 0, y: offset + 220, width: 400, height: documentHeight)
    }
}

extension ChatHistoryMediaModeTests {
    func testABotCommandAndAQuickReplyKeepTheRestOfTheText() throws {
        let bot = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(332)), firstName: "Mock bot")
        let interaction = ChatInteraction(chatLocation: .peer(bot.id), context: try sharedCardAccount())
        let session = InputContextLoomMedia(chatInteraction: interaction)
        let reply = InputContextEntry.shortcut(.init(id: 42, shortcut: "he", topMessage: EngineMessage(makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: bot.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, text: "Hello")), totalCount: 1))
        _ = session.prepare(.init(value: .list([]), kind: "command", entries: ["help": .command(.init(peer: EnginePeer(bot), command: .init(text: "help", description: ""))), "reply": reply], peers: []), result: nil)
        let commands = [("/", 1, ""), ("/he", 3, ""),
                        ("/he keep these words", 3, "keep these words"), ("/he  two", 3, " two"),
                        ("/he\nnext", 3, "\nnext"), ("/start@mock ", 12, "")]
        let malformed = [("/a@@b", 5, "/a@@b"), ("/@", 2, "/@"), ("/@b", 3, "/@b"),
                         ("/start@", 7, "/start@"), ("/a@b@c", 6, "/a@b@c")]
        let other = [("/heXYZ", 3, "/heXYZ"), ("/he!", 3, "/he!"), ("/a/b", 4, "/a/b"),
                     ("/start@mock!", 12, "/start@mock!"), ("abc", 3, "abc"), (" abc", 4, " abc")]
        for (start, (typed, caret, kept)) in (commands + malformed + other).map({ ("/help ", $0) }) + commands.dropLast().map({ ("", $0) }) {
            let bold: (Int) -> [ChatTextInputAttribute] = { kept.isEmpty ? [] : [.bold($0 - 2 ..< $0)] }
            let draft = ChatTextInputState(inputText: typed, selectionRange: caret ..< caret, attributes: bold(typed.utf16.count))
            interaction.update { $0.withUpdatedEffectiveInputState(draft) }
            _ = session.choose(start.isEmpty ? "reply" : "help", completing: !start.isEmpty, replacement: start)
            let expected = ChatTextInputState(inputText: start + kept, selectionRange: start.count ..< start.count, attributes: bold(start.count + kept.utf16.count))
            XCTAssertEqual(interaction.presentation.effectiveInput, expected, start + typed)
        }
    }
}
