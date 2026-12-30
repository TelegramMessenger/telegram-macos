import Foundation
import ChatHistoryModel
import ChatModeTypes
import HiddenChats
import HostedRows
import InAppSettings
import InputDataUI
import InputTextView
import InputView
import LoomSignalBridge
@_spi(LoomTools) import LoomUI
import PlatformServices
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

final class NoForward: ChatHistoryForwardMessagesObject {
    func chatHistoryPerformObserved(to peerId: EnginePeer.Id, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> { .complete() }
    func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { false }
}
extension ChatHistoryMediaModeTests {
    struct Mouse {
        let model: ChatLoomHistoryModel
        let window: TestWindow
        let send: (PlatformEventKind, CGPoint) throws -> Void
        let point: (Int) -> CGPoint
        let beside: CGPoint
        let highlighted: () -> [NSRange]
        let replaceRow: () throws -> Void
        let deleteRow: () -> Void
        let arrive: () throws -> Void
        func click(_ point: CGPoint) throws { for kind in [PlatformEventKind.mouseDown, .mouseUp] { try send(kind, point) } }
        func drag(from start: CGPoint) throws {
            for (kind, x) in [(PlatformEventKind.mouseDown, 0.0), (.mouseDragged, 20), (.mouseDragged, 40), (.mouseUp, 40)] { try send(kind, CGPoint(x: start.x + x, y: start.y)) }
        }
    }

    func withHistory(_ text: String, links: [(String, String)], quote: String? = nil, _ body: (Mouse) throws -> Void) throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            installChatHistoryTestHooks(forwardObject: { NoForward() })
            interaction.update { $0.updatingHeader { $0.peer = peer } }
            let frame = CGRect(x: 0, y: 0, width: 460, height: 400)
            func entity(_ part: String, _ type: MessageTextEntityType) -> MessageTextEntity {
                let range = (text as NSString).range(of: part)
                return MessageTextEntity(range: range.location ..< NSMaxRange(range), type: type)
            }
            let entities = links.map { entity($0.0, .TextUrl(url: $0.1)) } + (quote.map { [entity($0, .BlockQuote(isCollapsed: false))] } ?? [])
            let message = plainTextMessage(chat: peer, text: text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)])
            func makeItem(_ shown: EngineRawMessage) throws -> ChatCompactTextItem {
                let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: bubbleTestEntry(shown, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: false))
                _ = item.makeSize(frame.width)
                return item
            }
            var item: ChatCompactTextItem! = try makeItem(message)
            try withSelectableHistory(context, interaction, frame, [item]) { window, model, host, view in
                LoomAppMenuHooks.customPresenter = { _, _ in true }
                func merge(_ transition: ChatHistoryTransition) {
                    model.merge(with: transition)
                    view.updateNow()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                }
            let target = try XCTUnwrap(host.list.drawnTarget(for: item))
            let rect = target.rootRect(try XCTUnwrap(target.selectables.first).frame)
            let mouse = Mouse(model: model, window: window, send: { type, point in
                window.mouse(type, at: point)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }, point: { line in
                view.convert(CGPoint(x: rect.minX + 8, y: rect.minY + 8 + CGFloat(line) * rect.height / (quote == nil ? 3 : 2)), to: nil)
            }, beside: view.convert(CGPoint(x: frame.width - 6, y: rect.midY), to: nil), highlighted: {
                host.list.drawnTarget(for: item)?.selectables.filter { $0.layout.hasSelectText }.map { $0.layout.selectedRange.range } ?? []
            }, replaceRow: {
                item = try makeItem(message)
                merge(ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, item)], state: .down(false)))
            }, deleteRow: {
                item = nil
                model.merge(with: ChatHistoryTransition(deleted: [0], inserted: [], updated: [], state: .down(false)))
                for _ in 0 ..< 3 { window.showChanges(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)) }
            }, arrive: {
                merge(ChatHistoryTransition(deleted: [], inserted: [(0, try makeItem(self.plainTextMessage(chat: peer, id: 2, text: "new words")))], updated: [], state: .down(false)))
            })
            try body(mouse)
            }
        }
    }

    private func withSelectableHistory(_ context: MediaModeTestContext, _ interaction: ChatInteraction, _ frame: CGRect, _ items: [HostedRowItem],
                                       _ body: (TestWindow, ChatLoomHistoryModel, ChatLoomHistoryListHost, LoomView) throws -> Void) throws {
        let window = UITestBootstrap.pointerWindow(size: frame.size)
        context.playbackWindow = window
        let presenter = LoomAppMenuHooks.customPresenter
        defer { LoomAppMenuHooks.customPresenter = presenter; selectManager.removeAll(); context.playbackWindow = nil; window.close() }
        let (model, host) = try UITestBootstrap.historyHost(interaction.context, in: window, size: frame.size)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        let view = try XCTUnwrap(host.list.loomView)
        view.updateNow()
        let selection = ChatSelectText(source: host)
        selection.initializeHandlers(for: window, chatInteraction: interaction)
        defer { selection.removeHandlers(for: window) }
        for _ in 0 ..< 3 { window.showChanges(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)) }
        try body(window, model, host, view)
    }

    func testMenuLinkHighlightFollowsTheNextClick() throws {
        let text = "firstlink\nplain words\nsecondlink"
        func range(_ part: String) -> NSRange { (text as NSString).range(of: part) }
        try withHistory(text, links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")]) { mouse in
            for (line, expected) in [(0, [range("firstlink")]), (2, [range("secondlink")]), (1, [])] {
                try mouse.send(.rightMouseDown, mouse.point(line))
                XCTAssertEqual(mouse.highlighted(), expected)
            }
            for point in [mouse.point(1), mouse.beside] {
                try mouse.send(.rightMouseDown, mouse.point(0))
                XCTAssertEqual(mouse.highlighted(), [range("firstlink")])
                try mouse.click(point)
                XCTAssertEqual(mouse.highlighted(), [])
                XCTAssertTrue(selectManager.isEmpty)
            }
        }
    }

    func testATapOnAMessageOpensItsMenuOnAPhone() throws {
        try withHistory("firstlink\nplain words\nlast words", links: [("firstlink", "https://example.org/1")]) { mouse in
            var menus = 0
            LoomAppMenuHooks.customPresenter = { _, _ in menus += 1; return true }
            defer { ChatLoomDrawnRowNative.tapOpensMenu = false }
            for (phone, line, count) in [(false, 1, 0), (true, 0, 0), (true, 1, 1)] {
                ChatLoomDrawnRowNative.tapOpensMenu = phone
                try mouse.click(mouse.point(line))
                XCTAssertEqual(menus, count, "\(phone) \(line)")
            }
        }
    }

    func testPlainClickDropsADraggedSelection() throws {
        let text = "firstlink\nplain words\nsecondlink"
        try withHistory(text, links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")]) { mouse in
            for menuFirst in [false, true] {
                for point in [mouse.point(1), mouse.beside] {
                    if menuFirst { try mouse.send(.rightMouseDown, mouse.point(0)) }
                    let start = mouse.point(1)
                    try mouse.drag(from: start)
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    try mouse.send(.rightMouseDown, CGPoint(x: start.x + 10, y: start.y))
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    try mouse.click(point)
                    XCTAssertEqual(mouse.highlighted(), [])
                }
            }
            try mouse.drag(from: mouse.point(1))
            XCTAssertTrue(selectManager.marksText(in: mouse.model))
            try mouse.replaceRow()
            XCTAssertTrue(selectManager.marksText(in: mouse.model))
            mouse.deleteRow()
            XCTAssertFalse(selectManager.marksText(in: mouse.model))
        }
    }

    func testAHeldSelectionStartsWhereItBeganAfterAMessageArrives() throws {
        try withHistory("firstlink\nplain words\nlast words", links: []) { mouse in
            let start = mouse.point(1), end = CGPoint(x: start.x + 40, y: start.y)
            try mouse.send(.mouseDown, start)
            try mouse.send(.mouseDragged, end)
            let letter = try XCTUnwrap(mouse.highlighted().first).location
            try mouse.arrive()
            try mouse.send(.mouseDragged, end)
            XCTAssertEqual(mouse.highlighted().first?.location, letter)
            try mouse.send(.mouseUp, end)
        }
    }

    func testAHeldWholeMessageSelectionStartsWhereItBeganAfterAMessageArrives() throws {
        try withRows(5141, (1 ... 6).map { Line(text: "message \($0)") }, bubbles: true, held: 1) { rows in
            let start = try rows.point(1, 300), end = try rows.point(4, 300)
            rows.send(.mouseDown, start)
            rows.send(.mouseDragged, end)
            XCTAssertEqual(rows.selected, Set((2 ... 5).map(rows.id)))
            rows.arrive()
            rows.send(.mouseDragged, CGPoint(x: end.x + 5, y: end.y))
            XCTAssertEqual(rows.selected, Set((2 ... 6).map(rows.id)))
            rows.send(.mouseUp, end)
        }
    }

    func testScrollingWithTheButtonHeldSelectsEveryMessageBetween() throws {
        let input = ChatPreviewParagraphActionTests.PointerHost(), platform = Platform.current, pin = TelegramMediaAction(action: .pinnedMessageUpdated)
        defer { Platform.install(platform) }
        try withRows(5142, (1 ... 60).map { Line(text: "message \($0)", media: $0 == 30 ? [pin] : []) }, bubbles: true) { rows in
            Platform.install(Platform.headless(input: DesktopInput(host: input)))
            input.pressedMouseButtons = 1
            for (before, unchanged) in [([], [30]), ([20], [20, 30]), (Array(1 ... 60), [])] as [([Int32], [Int32])] {
                _ = rows.show(59)
                rows.interaction.update { $0.withoutSelectionState().withSelectedMessages(before.map(rows.id)) }
                let start = try rows.point(57, 300)
                rows.send(.mouseDown, start)
                rows.send(.mouseDragged, CGPoint(x: start.x, y: start.y + 12))
                for row in [5, 40, 5] {
                    let first = rows.show(row), changed = Set(try XCTUnwrap(rows.selected).map(\.id)).symmetricDifference(before)
                    XCTAssertLessThan(abs(first - Int32(row)), 15)
                    XCTAssertEqual(changed, Set(first ... 58).subtracting(unchanged), "\(before.count) \(row)")
                }
                rows.send(.mouseUp, start)
            }
        }
    }

    func testClickDropsTheHighlightOfAReplacedQuotePost() throws {
        try withHistory("firstlink\nsecondlink\nquoted words", links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")], quote: "quoted words") { mouse in
            for replacements in 0 ... 2 {
                for point in [mouse.point(1), mouse.beside] {
                    try mouse.send(.rightMouseDown, mouse.point(0))
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    for _ in 0 ..< replacements { try mouse.replaceRow() }
                    XCTAssertEqual(mouse.highlighted().count, 1, "the new row keeps the highlight")
                    try mouse.click(point)
                    XCTAssertEqual(mouse.highlighted(), [], "\(replacements)")
                }
                try mouse.send(.rightMouseDown, mouse.point(0))
                for _ in 0 ..< replacements { try mouse.replaceRow() }
                try mouse.send(.rightMouseDown, mouse.point(1))
                XCTAssertEqual(mouse.highlighted(), [NSRange(location: 10, length: 10)], "\(replacements)")
                selectManager.removeAll()
            }
        }
    }

    private struct Rows {
        let interaction: ChatInteraction
        let place: (Int, Int?, CGFloat) throws -> CGPoint
        let beside: (Int) throws -> CGPoint
        let drag: (CGPoint, CGPoint) throws -> Void
        let click: (CGPoint, Int) -> Void
        let menu: (CGPoint) throws -> [ContextMenuItem]
        let closeMenu: () -> Void
        let openWindow: (ChatInteraction) -> Void
        let send: (PlatformEventKind, CGPoint) -> Void
        let arrive: () -> Void
        let show: (Int) -> Int32

        var selected: Set<EngineMessage.Id>? { interaction.presentation.selectionState?.selectedIds }
        func point(_ row: Int, _ x: CGFloat, part: Int? = nil) throws -> CGPoint { try place(row, part, x) }
        func id(_ value: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: interaction.peerId, namespace: Namespaces.Message.Cloud, id: value) }
    }

    private struct Line {
        let text: String
        var mine = false
        var flags: EngineMessage.Flags = []
        var attributes: [EngineMessage.Attribute] = []
        var media: [EngineRawMedia] = []
        var replyTo: Int?
    }

    private func withRows(_ id: Int64, _ lines: [Line], render: ChatItemRenderType = .bubble, album: Bool = false, supergroup: Bool = false, bubbles: Bool = false, held: Int = 0, _ body: (Rows) throws -> Void) throws {
        applyMacEnglishStrings()
        let previous = theme
        defer { telegramUpdateTheme(previous, animated: false) }
        if bubbles { telegramUpdateTheme(generateTheme(palette: previous.colors, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: previous.wallpaper, liquidGlass: false), animated: false) }
        installChatHistoryTestHooks(forwardObject: { NoForward() })
        let chat = try resizeConversation(id: id, title: "Copied rows"), interaction = chat.interaction
        let context = try sharedCardAccount()
        interaction.update { $0.updatingHeader { $0.peer = chat.peers[chat.groupId] } }
        interaction.withToggledSelectedMessage = { interaction.update($0) }
        let group = album ? EngineMessage.GroupInfo(stableId: UInt32(id)) : nil
        var messages: [EngineRawMessage] = []
        for (index, line) in lines.enumerated() {
            var attributes = line.attributes, replied = EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>()
            if let target = line.replyTo.map({ messages[$0] }) {
                attributes.append(ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                replied[target.id] = target
            }
            messages.append(makeChatTestMessage(stableId: UInt32(index + 1), id: EngineMessage.Id(peerId: chat.groupId, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group,
                                                timestamp: 1_800_000_000 + Int32(index) * 60, flags: line.mine ? line.flags : line.flags.union(.Incoming), author: line.mine ? chat.me : chat.friend,
                                                text: line.text, attributes: attributes, media: line.media, peers: chat.peers, associatedMessages: replied))
        }
        let channel = makeChatTestChannel(id: chat.groupId, accessHash: .personal(1), title: "Group", info: .group(.init(flags: [])), defaultBannedRights: TelegramChatBannedRights(flags: [.banSendPhotos], untilDate: Int32.max))
        run(context.account.postbox) { transaction in
            transaction.updatePeersInternal([chat.friend, chat.me] + [supergroup ? channel : chat.peers[chat.groupId]].compactMap { $0 }, update: { _, updated in updated })
            _ = transaction.addMessages(messages.map {
                EngineTestStoreMessage(id: $0.id, customStableId: nil, globallyUniqueId: nil, groupingKey: $0.groupingKey, threadId: nil, timestamp: $0.timestamp, flags: EngineTestStoreMessageFlags($0.flags), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: $0.author?.id, text: $0.text, attributes: $0.attributes, media: $0.media)
            }, location: .Random)
        }

        let frame = CGRect(x: 0, y: 0, width: 460, height: 600)
        let entries = messages.map { ChatHistoryEntry.MessageEntry($0, $0.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()) }
        let items: [HostedRowItem] = prepareRows(group.map { [.groupedPhotos(entries, groupInfo: $0)] } ?? entries, interaction: interaction, width: frame.width).reversed()
        for item in items { _ = item.makeSize(frame.width) }
        try withSelectableHistory(context, interaction, frame, Array(items.reversed().dropFirst(held))) { window, model, host, view in
            let secondWindow = UITestBootstrap.pointerWindow(size: frame.size), secondSelection = ChatSelectText(source: host)
            defer { secondSelection.removeHandlers(for: secondWindow); secondWindow.close() }
            func textRect(_ row: Int, _ part: Int? = nil) throws -> CGRect {
                let target = try XCTUnwrap(host.list.drawnTarget(for: items[row])), texts = target.selectables
                return target.rootRect(try XCTUnwrap(part.map { texts.filter(\.layout.mayItems)[$0] } ?? texts.last).frame)
        }
        func send(_ type: PlatformEventKind, _ point: CGPoint) {
            window.mouse(type, at: point)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        var shown: LoomMenuHost?
        if supergroup { interaction.update { $0.updatingHeader { ($0.peer, $0.canPinMessage) = (channel, false) } } }
        try body(Rows(interaction: interaction, place: { row, part, x in
            let rect = try textRect(row, part)
            return view.convert(CGPoint(x: x < 0 ? rect.maxX + x : rect.minX + x, y: rect.midY), to: nil)
        }, beside: { row in
            let rect = try textRect(row)
            return view.convert(CGPoint(x: rect.midX, y: rect.minY - 3), to: nil)
        }, drag: { start, end in
            send(.mouseDown, start)
            send(.mouseDragged, CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2))
            send(.mouseDragged, end)
            send(.mouseUp, end)
        }, click: { point, count in
            for clicks in 1 ... count { [.mouseDown, .mouseUp].forEach { window.mouse($0, at: point, clicks: clicks) } }
        }, menu: { point in
            var opened: [ContextMenuItem]?
            LoomAppMenuHooks.customPresenter = { menu, _ in (shown, opened) = (menu, menu.items); return true }
            send(.rightMouseDown, point)
            let deadline = Date(timeIntervalSinceNow: 5)
            while opened == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            return try XCTUnwrap(opened, "the menu opens")
        }, closeMenu: { shown?.options.onClose?() }, openWindow: { secondSelection.initializeHandlers(for: secondWindow, chatInteraction: $0) }, send: send, arrive: {
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.reversed().prefix(held).enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
            view.updateNow()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }, show: { row in
            model.scroll(to: .center(id: items[row].stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            return Int32(items.count - host.selectionRow(at: host.selectionCoordinates?.point(fromWindow: window.pointerLocation) ?? .zero))
        }))
        }
    }

    private func copied(_ action: () -> Void) -> MemoryPasteboard {
        let previous = Platform.current, board = MemoryPasteboard()
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(previous) }
        action()
        let deadline = Date(timeIntervalSinceNow: 2)
        while !board.hasString, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return board
    }

    private func copySelected(_ items: [ContextMenuItem]) -> ContextMenuItem? { items.first { $0.title == "Copy Selected Text" } }

    func testMenuCopiesEveryMessageOfADraggedSelection() throws {
        let quoted = "quoted words\nafter the quote"
        let quote = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 12, type: .BlockQuote(isCollapsed: false))])
        let lines = [Line(text: "first message here"), Line(text: quoted, mine: true, attributes: [quote]), Line(text: "last message here"), Line(text: "not selected at all")]
        for render in [ChatItemRenderType.bubble, .list] {
            try withRows(render == .bubble ? 5101 : 5111, lines, render: render) { rows in
                for (start, end) in [((0, CGFloat(1)), (2, CGFloat(-1))), ((2, CGFloat(-1)), (0, CGFloat(1)))] {
                    for clicked in 0 ... 2 {
                        try rows.drag(rows.point(start.0, start.1), rows.point(end.0, end.1))
                        let label = "\(render) row \(clicked)"
                        let text = try sameCopy(rows.menu(rows.point(clicked, 6)), label, requireRich: true)
                        let texts = ["first message here", "quoted words", "after the quote", "last message here"]
                        let parts = ["Alice, [", texts[0], "Me, [", texts[1], texts[2], "Alice, [", texts[3]]
                        var rest = text[...]
                        for part in parts {
                            let found = try XCTUnwrap(rest.range(of: part), "\(label): \(part) in \(text)")
                            rest = rest[found.upperBound...]
                        }
                        XCTAssertFalse(text.contains("not selected"), label)
                    }
                }
                let beside = try XCTUnwrap(copySelected(rows.menu(rows.beside(0))))
                XCTAssertTrue(copied { beside.handler?() }.string(forType: .string)?.contains("last message here") == true)
                let outside = try rows.menu(rows.point(3, 6))
                XCTAssertNil(copySelected(outside))
                let copyText = try XCTUnwrap(outside.first { $0.title == "Copy Text" })
                XCTAssertEqual(copied { copyText.handler?() }.string(forType: .string), "not selected at all")
            }
        }
    }

    func testAMenuThatStartedASelectionLeavesTheKeysToIt() throws {
        try withRows(5191, [Line(text: "first message here"), Line(text: "last message here")]) { rows in
            var returns = 0
            rows.interaction.focusInputField = { returns += 1 }
            for selecting in [false, true] {
                _ = try rows.menu(rows.point(0, 6))
                if selecting { rows.interaction.update { $0.withSelectionState() } }
                rows.closeMenu()
            }
            XCTAssertEqual(returns, 1)
        }
    }

    func testOnlyTextThatMayLeaveTheChatIsOffered() throws {
        let smile = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 6 ..< 8, type: .CustomEmoji(stickerPack: nil, fileId: 7))])
        let spoiler = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 5 ..< 11, type: .Spoiler)])
        try withRows(5181, [Line(text: "first 👍 words", attributes: [smile]), Line(text: "seen hidden seen", attributes: [spoiler]), Line(text: "kept here", flags: [.CopyProtected])]) { rows in
            func offered(_ row: Int, to end: Int? = nil) throws -> String? {
                try rows.drag(rows.point(row, 1), rows.point(end ?? row, -1))
                return selectManager.offeredText
            }
            XCTAssertNil(try offered(1))
            XCTAssertNil(try offered(0, to: 1))
            rows.click(try rows.point(2, -4), 3)
            XCTAssertNil(selectManager.offeredText)
            XCTAssertEqual(try offered(0), "first 👍 words")
            let group = try XCTUnwrap(rows.interaction.peer as? TelegramGroup)
            rows.interaction.update { $0.updatingHeader { $0.peer = group.updateFlags(flags: [.copyProtectionEnabled], version: 1) } }
            XCTAssertNil(selectManager.offeredText)
        }
    }

    func testMenuCopiesASelectionInsideOneMessageAsBefore() throws {
        let text = "plain docs words"
        let link = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 6 ..< 10, type: .TextUrl(url: "https://example.org/docs"))])
        let first = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 4, type: .TextUrl(url: "https://example.org/docs"))])
        try withRows(5121, [Line(text: text, attributes: [link]), Line(text: "second"), Line(text: "docs and more", attributes: [first]), Line(text: "docs", attributes: [first])]) { rows in
            try rows.drag(rows.point(0, 1), rows.point(0, -1))
            let whole = try XCTUnwrap(copySelected(rows.menu(rows.point(0, 6))))
            let board = copied { whole.handler?() }
            XCTAssertEqual(board.string(forType: .string), text)
            let selected = try XCTUnwrap(selectManager.renderSelectedText(copying: true)?.copy)
            XCTAssertFalse(selected.attributes.isEmpty)
            XCTAssertEqual(board.data(forType: PlatformPasteboardType("TelegramTextPboardType")), copied { _ = selected.write() }.data(forType: PlatformPasteboardType("TelegramTextPboardType")))

            let wide = try rows.point(0, -1).x - rows.point(0, 1).x
            try rows.drag(rows.point(0, wide * 0.33), rows.point(0, -1))
            let range = try XCTUnwrap(selectManager.renderSelectedText()?.text)
            let part = try XCTUnwrap(copySelected(rows.menu(rows.point(0, -8))))
            let copy = try XCTUnwrap(copied { part.handler?() }.string(forType: .string))
            XCTAssertTrue(text.hasSuffix(copy) && copy != text && copy.hasSuffix(range) && !copy.contains("["), copy)

            let formatting = DeviceSettings.enableRTF
            DeviceSettings.enableRTF = false
            defer { DeviceSettings.enableRTF = formatting }
            for (row, expected) in [(2, "docs and more"), (3, "https://example.org/docs")] {
                try rows.drag(rows.point(row, 1), rows.point(row, -1))
                let plain = try XCTUnwrap(copySelected(rows.menu(rows.beside(row))))
                XCTAssertEqual(copied { plain.handler?() }.string(forType: .string), expected)
            }
        }
    }

    func testMenuLeavesProtectedMessagesOutOfADraggedSelection() throws {
        try withRows(5131, [Line(text: "open first"), Line(text: "secret middle", flags: .CopyProtected), Line(text: "open last")]) { rows in
            try rows.drag(rows.point(0, 1), rows.point(2, -1))
            let item = try XCTUnwrap(copySelected(rows.menu(rows.point(0, 6))))
            let text = try XCTUnwrap(copied { item.handler?() }.string(forType: .string))
            XCTAssertTrue(text.contains("open first") && text.contains("open last") && !text.contains("secret"), text)
            XCTAssertNil(copySelected(try rows.menu(rows.point(1, 6))))
        }
    }

    func testKeyboardCopiesNoTextOfAProtectedMessage() throws {
        try withRows(5134, [Line(text: "open words"), Line(text: "secret words", flags: .CopyProtected)]) { rows in
            for (row, clicks, text) in [(0, 2, "words"), (0, 3, "open words"), (1, 2, nil), (1, 3, nil)] as [(Int, Int, String?)] {
                rows.click(try rows.point(row, -4), clicks)
                XCTAssertFalse(selectManager.isEmpty)
                XCTAssertEqual(copied { selectManager.copy() }.string(forType: .string), text)
            }
        }
    }

    func testMenuCopiesByTheRulesOfItsOwnChat() throws {
        try withRows(5135, [Line(text: "open first"), Line(text: "open last")]) { rows in
            let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5136))
            let protected = makeChatTestChannel(id: channelId, accessHash: nil, title: "Protected", username: nil, info: .broadcast(.init(flags: [])), flags: .copyProtectionEnabled)
            let other = ChatInteraction(chatLocation: .peer(channelId), context: rows.interaction.context, mode: .history)
            other.update { $0.updatingHeader { $0.peer = protected } }
            rows.openWindow(other)
            try rows.drag(rows.point(0, 1), rows.point(1, -1))
            let item = try XCTUnwrap(copySelected(rows.menu(rows.point(0, 6))))
            let text = copied { item.handler?() }.string(forType: .string) ?? ""
            XCTAssertTrue(text.contains("open first") && text.contains("open last"), text)
            rows.interaction.update { $0.updatingHeader { $0.peer = protected } }
            XCTAssertFalse(copied { item.handler?() }.hasString)
        }
    }

    func testMenuCopiesTickedMessagesLikeTheKeyboard() throws {
        try withRows(5141, [Line(text: "first ticked"), Line(text: "not ticked"), Line(text: "second ticked", mine: true), Line(text: "secret", flags: .CopyProtected)]) { rows in
            for ids in [[1, 3], [1]] as [[Int32]] {
                let text = try ticked(rows, ids, at: 0)
                XCTAssertTrue(text.hasPrefix("> Alice, [") && text.contains("]:\nfirst ticked"), text)
                XCTAssertEqual(text.contains("\n\n> Me, [") && text.hasSuffix("]:\nsecond ticked"), ids.count == 2)
            }
            rows.interaction.update { $0.withoutSelectionState().withSelectedMessages([rows.id(1), rows.id(4)]) }
            XCTAssertNil(copySelected(try rows.menu(rows.point(0, 6))))
        }
    }

    func testMenuCopiesOneTextWhenTheDragStopsBeforeTheNext() throws {
        try withRows(5261, [Line(text: "first message here"), Line(text: "second")]) { rows in
            try rows.drag(rows.point(0, 1), rows.point(1, 0))
            let item = try XCTUnwrap(copySelected(rows.menu(rows.point(0, 6))))
            XCTAssertEqual(copied { item.handler?() }.string(forType: .string), "first message here")
        }
    }

    func testAReplyWithoutItsOriginalIsLeftOutOfAChatWithHiddenHistory() throws {
        try withRows(5269, [Line(text: "answer")]) { rows in
            let reply = ReplyMessageAttribute(messageId: rows.id(7), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
            let answer = makeChatTestMessage(stableId: 1, id: rows.id(1), timestamp: 1_800_000_000, text: "answer", attributes: [reply])
            XCTAssertNotNil(answer.replyAttribute)
            XCTAssertNil(HiddenChatsContext.context(for: rows.interaction.interactionContext.account).withoutHiddenReply(answer, floor: 1).replyAttribute)
        }
    }

    func testTickedMessagesKeepHiddenWordsAndLoginCodes() throws {
        let spoiler = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 6, type: .Spoiler)])
        try withRows(5145, [Line(text: "hidden words", attributes: [spoiler]), Line(text: "hidden photo", attributes: [spoiler], media: [localTestPhoto(706)])]) { rows in
            let text = try ticked(rows, [1, 2], at: 0)
            XCTAssertTrue(text.contains("]:\nhidden words\n\n> Alice, [") && text.hasSuffix("]:\n🖼 hidden photo"), text)
            for peerId in [servicePeerId, verifyCodePeerId] {
                let code = makeChatTestMessage(stableId: 9, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 9), timestamp: scheduleWhenOnlineTimestamp, text: "Login code: 12345")
                XCTAssertEqual(ChatSelectionCopyLoom.transcript([code], timeDifference: 0, threadId: nil), "> :\nLogin code: 12345")
                XCTAssertFalse(pullText(from: code).string.contains("12345"))
            }
        }
    }

    private func sameCopy(_ items: [ContextMenuItem], _ label: String, requireRich: Bool = false) throws -> String {
        let item = try XCTUnwrap(copySelected(items), label)
        let menu = copied { item.handler?() }, keyboard = copied { selectManager.copy() }
        let text = try XCTUnwrap(menu.string(forType: .string), label)
        XCTAssertEqual(text, keyboard.string(forType: .string), label)
        let rich = PlatformPasteboardType("TelegramTextPboardType")
        if requireRich { XCTAssertNotNil(menu.data(forType: rich), label) }
        XCTAssertEqual(menu.data(forType: rich), keyboard.data(forType: rich), label)
        return text
    }

    private func ticked(_ rows: Rows, _ ids: [Int32], at row: Int) throws -> String {
        rows.interaction.update { $0.withoutSelectionState().withSelectedMessages(ids.map(rows.id)) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        return try sameCopy(rows.menu(rows.point(row, 6)), "\(ids)")
    }

    private func song(_ id: Int64) -> EngineRawMedia {
        localTestFile(id, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "t.mp3")])
    }

    func testMenuCopiesEverySelectedPartOfOneRow() throws {
        let quote = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 6 ..< 11, type: .BlockQuote(isCollapsed: false))])
        let page = InstantPage(blocks: ["one", "two", "three"].map { .paragraph(.plain($0)) }, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let files = ["one", "two", "three"].enumerated().map { index, text in
            Line(text: text, media: [localTestFile(Int64(index) + 600, mime: "application/pdf", attributes: [.FileName(fileName: "r\(index).pdf")])])
        }
        let cases: [(String, [Line], [String])] = [
            ("album", files, ["one", "two", "three"]),
            ("page", [Line(text: "", attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])], ["one", "two", "three"]),
            ("quote", [Line(text: "above\ninner\nbelow", attributes: [quote])], ["above", "inner", "below"]),
        ]
        for (index, (name, lines, texts)) in cases.enumerated() {
            try withRows(5151 + Int64(index) * 10, lines, album: name == "album") { rows in
                for part in texts.indices {
                    try rows.drag(rows.point(0, 1, part: 0), rows.point(0, -1, part: texts.count - 1))
                    XCTAssertEqual(try sameCopy(rows.menu(rows.point(0, 6, part: part)), "\(name) \(part)"), texts.joined(separator: "\n"))
                }
            }
        }
    }

    func testASelectionThatStartsInsideAMessageKeepsItsAuthorAndDate() throws {
        let quote = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 6 ..< 11, type: .BlockQuote(isCollapsed: false))])
        for (index, render) in [ChatItemRenderType.bubble, .list].enumerated() {
            try withRows(5191 + Int64(index) * 10, [Line(text: "above\ninner\nbelow", attributes: [quote]), Line(text: "tail", mine: true)], render: render) { rows in
                for part in 0 ... 2 {
                    for reversed in [false, true] {
                        let start = try rows.point(0, 1, part: part), end = try rows.point(1, -1)
                        try rows.drag(reversed ? end : start, reversed ? start : end)
                        let text = try sameCopy(rows.menu(rows.point(1, 6)), "\(render) \(part)")
                        let lines = text.split(separator: "\n").map(String.init)
                        XCTAssertEqual(lines.count, 6 - part, text)
                        XCTAssertTrue(lines.first?.hasPrefix("Alice, [") == true && lines.first?.hasSuffix("]:") == true, text)
                        XCTAssertEqual(Array(lines.dropFirst().prefix(3 - part)), Array(["above", "inner", "below"][part...]), text)
                        XCTAssertTrue(lines.dropLast().last?.hasPrefix("Me, [") == true && lines.last == "tail", text)
                    }
                }
            }
        }
    }

    private func menu(_ rows: Rows, _ ids: [Int32], ticked: Bool = true, source: ChatMenuItemSource = .general) -> [ContextMenuItem] {
        if ticked { rows.interaction.update { $0.withoutSelectionState().withSelectedMessages(ids.map(rows.id)) } }
        var items: [ContextMenuItem] = []
        let opened = expectation(description: "opened")
        let disposable = (rows.interaction.getMessages([rows.id(ids[0])], false) |> take(1) |> mapToSignal {
            $0.first.map { chatMenuItems(for: $0, entry: nil, textLayout: nil, chatInteraction: rows.interaction, source: source) } ?? .single([])
        }).start(next: { items = $0; opened.fulfill() })
        wait(for: [opened], timeout: 5)
        disposable.dispose()
        return items
    }

    private func makePoll(_ id: Int64, _ question: String) -> TelegramMediaPoll {
        TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: question, textEntities: [],
                          options: ["Red", "Green"].map { TelegramMediaPollOption(text: $0, entities: [], opaqueIdentifier: Data($0.utf8), date: nil, addedBy: nil) }, correctAnswers: nil,
                          results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }

    func testMenuOffersNoCopyOfAnExpiredPhotoAlone() throws {
        try withRows(5215, [Line(text: "once only", media: [TelegramMediaExpiredContent(data: .image)]), Line(text: "last")]) { rows in
            let text = try ticked(rows, [1, 2], at: 1)
            XCTAssertTrue(text.hasSuffix("]:\nlast") && !text.contains("once only"), text)
            let items = menu(rows, [1])
            XCTAssertFalse(items.isEmpty)
            XCTAssertNil(copySelected(items))
        }
    }

    func testPinIsOfferedWhereItIsAllowedThoughThatKindCannotBeSent() throws {
        try withRows(5217, [Line(text: "", media: [TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 5217), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])])], supergroup: true) { rows in
            let items = menu(rows, [1], ticked: false)
            XCTAssertTrue(items.contains { $0.title == "Pin" }, "\(items.map(\.title))")
        }
    }

    func testAMessageLinkIsCopiedAndARefusedOneIsSaid() throws {
        try withRows(5219, [Line(text: "words")], supergroup: true) { rows in
            let copy = try XCTUnwrap(menu(rows, [1], ticked: false).first { $0.title == "Copy Message Link" }), ask = LoomAsk.presentProvider
            defer { (LoomAsk.presentProvider, OfflineRequests.received) = (ask, nil) }
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0); var said = 0
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in said += 1 }
            for (link, reply) in [("t.m", Data([0xF4, 0x1A, 0xAB, 0x5D, 3, 0x74, 0x2E, 0x6D, 0, 0, 0, 0])), (nil, Data())] as [(String?, Data)] {
                OfflineRequests.received = { request in
                    guard String(describing: request.metadata).contains("exportMessageLink") else { return }
                    request.completed(request.parse(reply).map { .success(.init(result: $0, info: info)) } ?? .failure(.init(error: .init(errorCode: 400, errorDescription: "MESSAGE_ID_INVALID"), info: info)))
                }
                XCTAssertEqual(copied { copy.handler?() }.string(forType: .string), link)
                XCTAssertEqual(said, link == nil ? 1 : 0)
            }
        }
    }

    private func plan(_ tasks: [String], title: String = "Plan", flags: TelegramMediaTodo.Flags = [.othersCanComplete]) -> TelegramMediaTodo {
        TelegramMediaTodo(flags: flags, text: title, textEntities: [], items: tasks.enumerated().map { .init(text: $1, entities: [], id: Int32($0 + 1)) }, completions: [])
    }

    func testTaskMenuOpensOnAClickAndAsksForPremiumLikeTheCircle() throws {
        try withRows(5216, [Line(text: "", media: [plan(["Book"])])]) { rows in
            let present = LoomToast.presentProvider
            var toasts = 0
            defer { LoomToast.presentProvider = present }; LoomToast.presentProvider = { _, _ in toasts += 1; return nil }
            let task = menu(rows, [1], ticked: false, source: .todo(taskId: 1)).first { $0.title == "Book" }
            task?.childMenu?.items.first { $0.title == "Check" }?.handler?()
            XCTAssertTrue(task != nil && task?.handler == nil && toasts == 1)
        }
    }

    func testDeletingATaskKeepsWhatWasAddedMeanwhile() throws {
        let present = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = present }
        for (index, (opened, whileAsked)) in [(["Book", "Pack"], false), (["Book", "Pack"], true), (["Book"], false)].enumerated() {
            try withRows(5361 + Int64(index), [Line(text: "", mine: true, media: [plan(opened)])]) { rows in
                let account = rows.interaction.context.account
                let edited = expectation(description: "edited")
                var sent: [String]?
                func add() {
                    self.run(account.postbox) { transaction in
                        transaction.updateMessage(rows.id(1)) {
                            .update(EngineTestStoreMessage(id: $0.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: $0.timestamp,
                                                 flags: EngineTestStoreMessageFlags($0.flags), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: $0.author?.id,
                                                 text: "", attributes: [], media: [self.plan(opened + ["Pay"])]))
                        }
                    }
                }
                LoomAsk.presentProvider = {
                    if whileAsked { add() }
                    $7(["button": "ok"])
                }
                let task = menu(rows, [1], ticked: false, source: .todo(taskId: 1)).first { $0.title == opened[0] }
                let delete = try XCTUnwrap(task?.childMenu?.items.first { $0.title == "Delete Item" })
                if !whileAsked { add() }
                delete.handler?()
                let watch = (account.pendingUpdateMessageManager.updatingMessageMedia |> deliverOnMainQueue).start(next: { updating in
                    guard sent == nil, case let .update(media)? = updating[rows.id(1)]?.media else { return }
                    sent = (media.media as? TelegramMediaTodo)?.items.map(\.text)
                    edited.fulfill()
                })
                wait(for: [edited], timeout: 5)
                watch.dispose()
                XCTAssertEqual(sent, opened.dropFirst() + ["Pay"])
            }
        }
    }

    func testTickedSongKeepsItsCaption() throws {
        let spoiler = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 6, type: .Spoiler)])
        try withRows(5211, [Line(text: "words under", media: [song(701)]), Line(text: "hidden words", attributes: [spoiler], media: [song(702)]), Line(text: "", media: [song(703)]), Line(text: "last")]) { rows in
            let plain = try ticked(rows, [1], at: 0)
            XCTAssertTrue(plain.hasSuffix("]:\n🎵 Track - Band\nwords under"), plain)
            let covered = try ticked(rows, [2], at: 1)
            XCTAssertTrue(covered.hasSuffix("]:\n🎵 Track - Band\nhidden words"), covered)
            let bare = try ticked(rows, [3, 4], at: 3)
            XCTAssertTrue(bare.contains("]:\n🎵 Track - Band\n\n> Alice, ["), bare)
            let once = makeChatTestMessage(stableId: 9, id: rows.id(9), timestamp: 1_800_000_000, text: "once only", attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)], media: [song(704)])
            XCTAssertEqual(ChatSelectionCopyLoom.transcript([once], for: rows.interaction)?.hasSuffix("🎵 Track - Band"), true)
        }
    }

    func testTickedPollKeepsItsDescription() throws {
        let poll = makePoll(721, "Pick a colour")
        let spoiler = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 6, type: .Spoiler)])
        try withRows(5241, [Line(text: "words under", media: [poll]), Line(text: "colour", media: [poll]), Line(text: "hidden words", attributes: [spoiler], media: [poll]), Line(text: "", media: [poll]),
                            Line(text: "photo words", media: [localTestPhoto(722)]), Line(text: "last")]) { rows in
            let cases: [(Int32, String)] = [(1, "📊 Pick a colour\nwords under"), (2, "📊 Pick a colour\ncolour"),
                                            (3, "📊 Pick a colour\nhidden words"), (4, "📊 Pick a colour"), (5, "🖼 photo words")]
            for (id, expected) in cases {
                let text = try ticked(rows, [id, 6], at: 5)
                XCTAssertTrue(text.contains("]:\n\(expected)\n\n> Alice, ["), text)
            }
        }
    }

    func testMenuOffersCopyForTickedPollsAndChecklists() throws {
        let lines = [Line(text: "", media: [makePoll(731, "First question?")]), Line(text: "", mine: true, media: [makePoll(732, "Second question?")]),
                     Line(text: "", media: [plan(["Step"], title: "Checklist title", flags: [])]), Line(text: "", flags: .CopyProtected, media: [makePoll(733, "Locked question?")]),
                     Line(text: "", media: [makePoll(734, "")]), Line(text: "", media: [plan(["Step"], title: "", flags: [])]), Line(text: "", media: [localTestPhoto(735)])]
        try withRows(5245, lines) { rows in
            let polls = try sameCopy(menu(rows, [1, 2]), "polls")
            XCTAssertTrue(polls.contains("]:\n📊 First question?\n\n> Me, [") && polls.hasSuffix("]:\n📊 Second question?"), polls)
            XCTAssertTrue(try sameCopy(menu(rows, [3]), "todo").hasSuffix("]:\n☑️ Checklist title"))
            for ids in [[4], [1, 4], [5], [6], [7]] as [[Int32]] {
                let items = menu(rows, ids)
                XCTAssertFalse(items.isEmpty, "\(ids)")
                XCTAssertNil(copySelected(items), "\(ids)")
            }
        }
    }

    func testTickedReplyLeavesOutAMessageFromTheHiddenHistory() throws {
        try withRows(5221, [Line(text: "older words"), Line(text: "answer", mine: true, replyTo: 0), Line(text: "second answer", mine: true, replyTo: 1)]) { rows in
            let open = try ticked(rows, [2, 3], at: 1)
            XCTAssertTrue(open.contains("Alice: older words"), open)
            rows.interaction.hiddenChatsFloor = 1_800_000_060
            let hidden = try ticked(rows, [2, 3], at: 1)
            XCTAssertFalse(hidden.contains("Alice") || hidden.contains("older"), hidden)
            XCTAssertTrue(hidden.contains("]:\nanswer") && hidden.contains("Me: answer"), hidden)
        }
    }

    func testCopiedReplyLeavesOutAViewOnceCaption() throws {
        let once = AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)
        let opened = AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: 1_800_000_000)
        let bold = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
        let states: [([EngineMessage.Attribute], EngineRawMedia, String)] = [([once], localTestPhoto(711), "Photo"), ([once, bold], localTestPhoto(712), "Photo"), ([opened], TelegramMediaExpiredContent(data: .image), "Expired photo"), ([], TelegramMediaExpiredContent(data: .file), "Expired video")]
        for (index, (attributes, media, label)) in states.enumerated() {
            try withRows(5251 + Int64(index) * 10, [Line(text: "once only", attributes: attributes, media: [media]), Line(text: "answer", mine: true, replyTo: 0), Line(text: "last")]) { rows in
                let picked = try ticked(rows, [2, 3], at: 2)
                rows.interaction.update { $0.withoutSelectionState().withSelectedMessages([1, 3].map(rows.id)) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                let photo = try XCTUnwrap(copied { selectManager.copy() }.string(forType: .string))
                XCTAssertTrue(photo.contains("last") && photo.contains("]:\n\(label)\n"), "\(index): \(photo)")
                XCTAssertFalse(photo.contains("once only"), "\(index): \(photo)")
                rows.interaction.update { $0.withoutSelectionState() }
                try rows.drag(rows.point(1, 1), rows.point(2, -1))
                for text in [picked, try sameCopy(rows.menu(rows.point(2, 6)), "dragged")] {
                    XCTAssertTrue(text.contains("Alice\n") && text.contains("answer") && text.contains("last"), "\(index): \(text)")
                    XCTAssertFalse(text.contains("once only"), "\(index): \(text)")
                }
            }
        }
    }
}
