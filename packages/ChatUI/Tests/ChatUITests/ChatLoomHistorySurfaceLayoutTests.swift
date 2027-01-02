import Foundation; import PlatformServices
import ChatHistoryModel
import InputDataUI
@testable import LoomUI; import LoomApp
import TelegramCore
import TelegramTheme
import ThemeSettings
import LoomCore; import LoomSignalBridge; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func history(width: CGFloat = 460, height: CGFloat, count: Int, groupId: Int64 = 772, title: String = "History",
                         text: @escaping (Int) -> String = { "History message \($0) with text that wraps in a narrow window" })
        throws -> (TestWindow, ChatLoomHistoryListHost, (Int, CGFloat) throws -> ChatCompactTextItem, [CGFloat]) {
        applyMacEnglishStrings()
        let window = UITestBootstrap.window(size: CGSize(width: width, height: height), deferred: false)
        let group = try resizeConversation(id: groupId, title: title)
        let host = try UITestBootstrap.historyHost(group.interaction.context, in: window, size: window.frame.size).host, presentation = theme.new()
        func row(_ id: Int, _ width: CGFloat) throws -> ChatCompactTextItem {
            let message = group.message(Int32(id), incoming: id % 3 != 0, text: text(id))
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: width, height: height), entry: bubbleTestEntry(message, isRead: false), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = item.makeSize(width)
            return item
        }
        let rows = try (1 ... count).reversed().map { try row($0, width) }, heights = rows.map(\.height)
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        return (window, host, row, heights)
    }

    func testHistoryJumpPlacement() throws {
        applyMacEnglishStrings()
        let group = try resizeConversation(id: 798, title: "Jumps"), quote = group.message(1, incoming: true, text: "Saturday")
        let sticker = localTestFile(8, mime: "image/webp", attributes: [.Sticker(displayText: "🙂", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        let rows = prepareRows((2 ... 81).map { i -> ChatHistoryEntry in
            let id = Int32(i)
            switch i % 4 {
            case 1: return bubbleTestEntry(group.message(id, incoming: true, media: [localTestPhoto(Int64(id))]))
            case 2: return bubbleTestEntry(group.message(id, incoming: false, media: [sticker]))
            case 3: return bubbleTestEntry(group.message(id, incoming: true, text: "See you", attributes: [ReplyMessageAttribute(messageId: quote.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], associatedMessages: EngineSimpleDictionary([quote.id: quote])))
            default: return bubbleTestEntry(group.message(id, incoming: true, text: String(repeating: "History ", count: i)))
            }
        }, interaction: group.interaction)
        XCTAssertGreaterThan(Set(rows.map(\.height)).count, 3)
        let target = rows[59], id = target.stableId, focus = TableScrollFocus(focus: true)
        let center = 48 + max(0, 396 - group.interaction.bottomInset.with { $0 } - ceil(target.height)) / 2
        for animated in [false, true] {
            let jumps: [(TableScrollState, CGFloat)] = [
                (.center(id: id, innerId: nil, animated: animated, focus: focus, inset: 0), center),
                (.top(id: id, innerId: nil, animated: animated, focus: focus, inset: 67), 67),
                (.bottom(id: id, innerId: nil, animated: animated, focus: focus, inset: 0), 48)
            ]
            for (state, top) in jumps {
                for split in [rows.count, 40] {
                    let window = UITestBootstrap.window(size: CGSize(width: 460, height: 500), deferred: false)
                    defer { window.close() }
                    let host = try UITestBootstrap.historyHost(group.interaction.context, in: window, size: window.frame.size).host, view = host.list.view
                    host.model.contentInsets = PlatformEdgeInsets(top: 48, left: 0, bottom: 56, right: 0)
                    host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.prefix(split).enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
                    view.set("rows", .list(host.list.rows.enumerated().map { index, value in
                        guard index < 12, let row = LoomTableRow.identity(value) else { return value }
                        return LoomTableRow.row(height: 90, key: row.key, revision: row.revision)
                    }))
                    view.updateNow()
                    let key = host.list.key(for: target)
                    XCTAssertFalse(view.renderedRows().contains { $0.key == .int(key) })
                    var previous: Value?
                    for tap in 1 ... 2 {
                        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.indices.dropFirst(host.model.count).map { ($0, rows[$0]) }, updated: [], state: state))
                        let deadline = Date(timeIntervalSinceNow: 1)
                        while host.model.positionBridge.glide != nil && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
                        let tag = "\(state) loaded=\(split == rows.count) tap=\(tap)"
                        let row = try XCTUnwrap(view.renderedRows().first { $0.key == .int(key) }, tag)
                        XCTAssertEqual(row.rect.minY, top, accuracy: 0.5, tag)
                        guard case let .record(ix)? = view.value(of: "ix"), case let .record(data)? = ix[String(key)], case let .record(effect)? = data["fo"] else { XCTFail("Missing focus \(tag)"); continue }
                        XCTAssertNotEqual(effect["n"], previous, tag)
                        previous = effect["n"]
                    }
                }
            }
        }
    }

    func testReplyClickFocusesOriginalMessage() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let frame = CGRect(x: 0, y: 0, width: 460, height: 300)
            let window = UITestBootstrap.window(size: frame.size, deferred: false)
            defer { window.close() }
            let host = try UITestBootstrap.historyHost(interaction.context, in: window, size: window.frame.size).host
            let view = host.list.view
            let original = plainTextMessage(chat: peer, text: "Meet on Saturday")
            let quote = EngineMessageReplyQuote(text: "Saturday", offset: 8, entities: [], media: nil)
            let reply = plainTextMessage(chat: peer, id: 2, text: "See you then", replyTo: original)
                .withUpdatedAttributes([ReplyMessageAttribute(messageId: original.id, threadMessageId: nil, quote: quote, isQuote: true, innerSubject: nil)])
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: bubbleTestEntry(reply, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: false))
            _ = item.makeSize(frame.width)
            host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], state: .down(false)))
            view.updateNow()
            let key = try XCTUnwrap(host.list.drawnKey(for: item))
            let rect = view.rect(of: try XCTUnwrap(host.list.realizedRowPart(key: key, id: "reply-\(key)")))
            let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            var jumps = 0
            interaction.focusMessageId = { source, target, state in
                jumps += 1
                XCTAssertTrue(source == reply.id && target.messageId == original.id && target.string == quote.text && target.range == NSRange(location: 8, length: 8))
                guard case let .center(_, _, animated, focus, _) = state else { return XCTFail("Expected centered scroll") }
                XCTAssertTrue(animated && focus.focus)
            }
            _ = host.list.handleNative(window.mouseEvent(.mouseDown, at: point)); XCTAssertEqual(jumps, 0)
            _ = host.list.handleNative(window.mouseEvent(.mouseUp, at: point)); XCTAssertEqual(jumps, 1)
        }
    }

    #if canImport(AppKit)
    func testGroupHistoryDrawsEveryBubbleAtEveryInterfaceScale() throws {
        let (window, host, _, _) = try history(width: 631, height: 600, count: 4)
        defer { window.close() }
        let view = try XCTUnwrap(host.list.view as? LoomMacPageView), rows = host.model.list
        for density: CGFloat in [1, 1.1, 1.25, 1.5, 1.75, 2, 2.2, 2.5, 3, 3.5, 4, 1] {
            _ = view.prepareScale(LoomInterfaceScale(percent: 100, backing: density))
            view.renderAtNewScale()
            XCTAssertTrue(rows.elementsEqual(host.model.list, by: { $0 === $1 }))
            XCTAssertEqual(host.list.drawnKeys.count, 4)
            for key in host.list.drawnKeys { XCTAssertFalse(host.list.drawnRows.registration(for: key)?.texts.isEmpty ?? true) }
            XCTAssertNotNil(view.snapshotImage(scale: density))
        }
    }
    #endif

    func testDirectHistoryViewportResizeInsetsAndZeroDurationGlide() throws {
        let (window, host, row, _) = try history(height: 300, count: 30)
        defer { window.close() }
        let model = host.model, view = host.list.view
        let initialStructural = view.structuralAnimation
        XCTAssertTrue(model.container === view && view.superview === window.contentHost && view.enclosingChatHistoryModel === model)
        #if canImport(AppKit)
        XCTAssertEqual(view.accessibilityRole(), .list)
        #endif
        XCTAssertGreaterThan(try XCTUnwrap(view.pageScroll).maxScrollOffset, 100)
        host.surfaceAnimate(distance: 50, from: nil, duration: 0.5, timing: .easeInOut, completion: { _ in })
        XCTAssertTrue(host.hasActiveScrollGlide)
        host.surfaceAnimate(distance: 50, from: nil, duration: 0, timing: .linear, completion: { _ in })
        XCTAssertFalse(host.hasActiveScrollGlide)

        view.frame = NSRect(x: 0, y: 19, width: 520, height: 400)
        XCTAssertTrue(model.frame == NSRect(x: 0, y: 19, width: 520, height: 400) && model.twidgetViewport.size == NSSize(width: 520, height: 400) && view.bounds == NSRect(x: 0, y: 0, width: 520, height: 400))
        model.contentInsets = PlatformEdgeInsets(top: 48, left: 0, bottom: 56, right: 0)
        XCTAssertTrue(view.pageScroll?.contentInsetTop == 48 && view.pageScroll?.contentInsetBottom == 56 && view.structuralAnimation == initialStructural && host.hasPendingDrawnResizeRefresh)

        view.setFrameSize(NSSize(width: 580, height: 340))
        XCTAssertTrue(model.frame == NSRect(x: 0, y: 19, width: 580, height: 340) && view.pageScroll?.contentInsetBottom == 56)
        let passes = view.renderPasses
        host.surfaceLayout(frame: view.frame, insets: model.contentInsets)
        XCTAssertEqual(view.renderPasses, passes)
        view.setFrameSize(NSSize(width: 260, height: 340))
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, try row(31, 260))], updated: [], state: .none(liveUpdate: true)))
        XCTAssertEqual(model.positionBridge.engine.rowCount, 31)
        let emptyWin = UITestBootstrap.window(size: CGSize(width: 460, height: 300), deferred: false)
        defer { emptyWin.close() }
        let emptyHost = try UITestBootstrap.historyHost(resizeConversation(id: 773, title: "Empty").interaction.context, in: emptyWin, size: emptyWin.frame.size).host
        emptyHost.surfaceLayout(frame: NSRect(x: 0, y: 0, width: 520, height: 300), insets: emptyHost.model.contentInsets)
        XCTAssertFalse(emptyHost.hasPendingDrawnResizeRefresh)
    }

    func testMessagesThatFollowEachOtherQuicklyKeepTheHistoryAtItsEnd() throws {
        let (window, host, row, _) = try history(height: 300, count: 30)
        defer { window.close() }
        let model = host.model, view = host.list.view
        func pass(_ interval: Double) {
            #if !canImport(AppKit)
            Thread.sleep(forTimeInterval: interval)
            (view as! LoomView).advanceScrolling()
            #endif
        }
        XCTAssertTrue(model.positionBridge.isPinned)
        for id in 31 ... 33 {
            let before = try XCTUnwrap(view.pageScroll).maxScrollOffset
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, try row(id, 460))], updated: [], animated: true, state: .none(liveUpdate: true)))
            XCTAssertGreaterThan(try XCTUnwrap(view.pageScroll).maxScrollOffset, before)
            for _ in 0 ..< 2 { pass(0.01) }
            XCTAssertEqual(host.surfaceDistance ?? -1, 0, accuracy: 0.01)
            XCTAssertTrue(model.positionBridge.isPinned)
            XCTAssertNil(model.positionBridge.tracking)
        }
        XCTAssertTrue(host.hasActiveScrollGlide)
        pass(0.3)
        let scroll = try XCTUnwrap(view.pageScroll)
        XCTAssertEqual(try XCTUnwrap(view.shownScroll(in: host.list.scope)).rest, scroll.maxScrollOffset, accuracy: 0.01)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.01)
    }

    func testServiceItemResizeStaysInSyncWithoutStalling() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))
        let peer = makeChatTestChannel(id: peerId, title: "Service Layout", info: .group(.init(flags: [])))
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)

        func runOffMain(_ work: @escaping () -> Void) {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async { work(); done.signal() }
            done.wait()
        }
        func makeServiceOffMain(_ text: String, id: Int32, width: CGFloat, renderType: ChatItemRenderType) -> ChatLoomHistoryServiceItem? {
            var item: ChatLoomHistoryServiceItem?
            let action = TelegramMediaAction(action: .customText(text: text, entities: [], additionalAttributes: nil))
            let message = EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [action], peers: EngineSimpleDictionary([peerId: peer]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let entry: ChatHistoryEntry = .MessageEntry(message, EngineMessage.Index(message), true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), nil, isFakeMessage: true))
            runOffMain { item = ChatLoomHistoryServiceItem.make(NSSize(width: width, height: 30), entry: entry, interaction: interaction, presentation: theme.withUpdatedChatMode(true).withUpdatedWallpaper(ThemeWallpaper())) }
            return item
        }
        let shortList = try XCTUnwrap(makeServiceOffMain("Alice joined the group", id: 1, width: 500, renderType: .list))
        let initialText = shortList.serviceText
        runOffMain { for w in stride(from: CGFloat(420), through: 660, by: 20) { _ = shortList.makeSize(w, oldWidth: shortList.oldWidth) } }
        XCTAssertTrue(shortList.serviceText === initialText)

        let texts = ["Alice joined the group", "A much longer service message describing a group title change from Old Project Name to New Super Long Project Name", "Line one\nLine two"]
        defer { MessageBubbleStyle.apply(.standard) }
        for (renderType, pill) in [(ChatItemRenderType.bubble, 0), (.bubble, 1), (.list, 1)] {
            MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["servicePill": pill], tail: nil))
            for (index, text) in texts.enumerated() {
                let item = try XCTUnwrap(makeServiceOffMain(text, id: Int32(10 + index), width: 660, renderType: renderType))
                for width: CGFloat in [660, 400, 240, 660] {
                    runOffMain { _ = item.makeSize(width, oldWidth: item.oldWidth) }
                    let fresh = try XCTUnwrap(makeServiceOffMain(text, id: Int32(10 + index), width: width, renderType: renderType))
                    XCTAssertEqual(item.height, fresh.height, accuracy: 0.01)
                    XCTAssertTrue(item.serviceText.host.size == fresh.serviceText.host.size && item.servicePill == fresh.servicePill && item.serviceText.host.origins == fresh.serviceText.host.origins)
                    guard case let .record(shape) = item.servicePill, let contours = shape["contours"]?.asList else { return XCTFail("Missing service pill") }
                    XCTAssertEqual(!contours.isEmpty, renderType == .bubble && pill == 1)
                    XCTAssertEqual(item.presentation.chatServiceItemTextColor == .white, pill == 1)
                    if item.isBubbled {
                        XCTAssertEqual(item.serviceText.host.size.height, try XCTUnwrap(item.serviceText.host.origins.last).y + item.serviceText.host.lineHeight, accuracy: 0.01)
                    }
                }
            }
        }
    }

    #if canImport(AppKit)
    func testSidebarLiveResizeOnlyMeasuresVisibleRowsPreservesAnchorAndSettlesFinalLayout() throws {
        let initialWidth: CGFloat = 600, finalWidth: CGFloat = 480, height: CGFloat = 500, count = 160
        let samples = [
            "quick check.",
            "discussing the sidebar resize layout behavior across multiple lines when the chat pane narrows.",
            "with a longer paragraph that definitely wraps differently at six hundred points compared to four hundred eighty points, exercising text measurement, bubble height reflow, and scroll anchor stability during a live drag.",
            "containing an extended multi-sentence explanation of how compact chat bubbles recalculate line breaks as the split view divider moves smoothly from six hundred down to four hundred eighty points without stalling the main thread or measuring off-screen history rows until the resize gesture completes.",
        ]
        let (window, host, row, initialHeights) = try history(width: initialWidth, height: height, count: count, groupId: 873, title: "Live Resize") {
            "Message \($0) \(samples[$0 % samples.count])"
        }
        defer { window.close() }
        let model = host.model, view = host.list.view
        view.updateNow()

        let anchorIndex = 48, anchor = model.list[anchorIndex]
        model.scroll(to: .center(id: anchor.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        view.updateNow()

        let initialVisible = model.visibleRows()
        XCTAssertTrue(NSLocationInRange(anchorIndex, initialVisible))
        XCTAssertGreaterThan(initialVisible.location, 10)
        XCTAssertLessThan(initialVisible.max, 120)
        let initialAnchorY = model.clipBounds.maxY - model.rectOf(item: anchor).maxY

        view.viewWillStartLiveResize()
        XCTAssertTrue(model.isLiveResizing)

        for step in 1 ... 120 {
            let width = initialWidth - CGFloat(step), passesBefore = view.renderPasses
            view.setFrameSize(NSSize(width: width, height: height))
            XCTAssertLessThanOrEqual(view.renderPasses - passesBefore, 1, "resize step \(step)")

            if step == 60 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                XCTAssertTrue(host.hasPendingDrawnResizeRefresh)
                for index in 120 ..< count { XCTAssertEqual(model.list[index].oldWidth, initialWidth) }
                let midVisible = model.visibleRows()
                XCTAssertGreaterThan(midVisible.length, 0)
                for index in midVisible.min ..< midVisible.max { XCTAssertEqual(model.list[index].oldWidth, width) }
                XCTAssertEqual(model.clipBounds.maxY - model.rectOf(item: anchor).maxY, initialAnchorY, accuracy: 2.0)
            }
        }

        view.viewDidEndLiveResize()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        XCTAssertFalse(model.isLiveResizing)
        XCTAssertFalse(host.hasPendingDrawnResizeRefresh)

        var changedHeights = 0
        for (index, item) in model.list.enumerated() {
            XCTAssertEqual(item.oldWidth, finalWidth)
            XCTAssertEqual(item.height, try row(count - index, finalWidth).height, accuracy: 0.01)
            if abs(item.height - initialHeights[index]) > 0.5 { changedHeights += 1 }
        }
        XCTAssertGreaterThan(changedHeights, 40)
        XCTAssertEqual(model.clipBounds.maxY - model.rectOf(item: anchor).maxY, initialAnchorY, accuracy: 2.0)
    }
    #endif
}
