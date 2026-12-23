import AppKit; import PlatformServices
import ChatHistoryModel
import InputDataUI
@_spi(LoomTools) import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func historyHost(in window: NSWindow, interaction: ChatInteraction) throws -> ChatLoomHistoryListHost {
        let model = try ChatLoomHistoryModel(frame: XCTUnwrap(window.contentView).bounds)
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
        window.contentView?.addSubview(model.container)
        return host
    }

    private func history(width: CGFloat = 460, height: CGFloat, count: Int) throws -> (NSWindow, ChatLoomHistoryListHost) {
        applyMacEnglishStrings()
        let frame = NSMakeRect(0, 0, width, height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let group = try resizeConversation(id: 772, title: "History")
        let host = try historyHost(in: window, interaction: group.interaction)
        let presentation = theme.new()
        let rows = try (1 ... count).reversed().map { id in
            let message = group.message(Int32(id), incoming: id % 3 != 0, text: "History message \(id) with text that wraps in a narrow window")
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: cardEntry(message), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = item.makeSize(frame.width)
            return item
        }
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        return (window, host)
    }

    func testReplyClickFocusesOriginalMessage() throws {
        final class Click: NSEvent {
            var target: NSWindow?
            var point = CGPoint.zero
            var phaseType = NSEvent.EventType.leftMouseDown
            override var type: NSEvent.EventType { phaseType }
            override var window: NSWindow? { target }
            override var locationInWindow: NSPoint { point }
            override var clickCount: Int { 1 }
            override var modifierFlags: NSEvent.ModifierFlags { [] }
        }
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let frame = CGRect(x: 0, y: 0, width: 460, height: 300)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let host = try historyHost(in: window, interaction: interaction)
            let view = try XCTUnwrap(host.list.loomView)
            let original = plainTextMessage(chat: peer, text: "Meet on Saturday")
            let quote = EngineMessageReplyQuote(text: "Saturday", offset: 8, entities: [], media: nil)
            let reply = plainTextMessage(chat: peer, id: 2, text: "See you then", replyTo: original)
                .withUpdatedAttributes([ReplyMessageAttribute(messageId: original.id, threadMessageId: nil, quote: quote, isQuote: true, innerSubject: nil)])
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: cardEntry(reply), interaction: interaction, presentation: theme, channelCommentButton: false))
            _ = item.makeSize(frame.width)
            host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], state: .down(false)))
            view.updateNow()
            let key = try XCTUnwrap(host.list.drawnKey(for: item))
            let rect = view.rect(of: try XCTUnwrap(host.list.drawnPressable(key: key, id: "reply-\(key)")))
            let click = Click(); click.target = window; click.point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            var jumps = 0
            interaction.focusMessageId = { source, target, state in
                jumps += 1
                XCTAssertTrue(source == reply.id && target.messageId == original.id && target.string == quote.text && target.range == NSRange(location: 8, length: 8))
                guard case let .center(_, _, animated, focus, _) = state else { return XCTFail("Expected centered scroll") }
                XCTAssertTrue(animated && focus.focus)
            }
            _ = host.list.handleNative(click); XCTAssertEqual(jumps, 0)
            click.phaseType = .leftMouseUp
            _ = host.list.handleNative(click); XCTAssertEqual(jumps, 1)
        }
    }

    func testGroupHistoryDrawsEveryBubbleAtEveryInterfaceScale() throws {
        let (window, host) = try history(width: 631, height: 600, count: 4)
        defer { window.close() }
        let view = try XCTUnwrap(host.list.loomView)
        let rows = host.model.list
        for density: CGFloat in [1, 1.1, 1.25, 1.5, 1.75, 2, 2.2, 2.5, 3, 3.5, 4, 1] {
            view.setDeveloperRasterScale(density)
            view.updateNow()
            XCTAssertTrue(rows.elementsEqual(host.model.list, by: { $0 === $1 }))
            XCTAssertEqual(host.list.drawnKeys.count, 4)
            for key in host.list.drawnKeys { XCTAssertFalse(host.list.drawnRows?.registration(for: key)?.texts.isEmpty ?? true) }
            XCTAssertNotNil(view.renderedImage(of: view.bounds, scale: density))
        }
    }

    func testDirectHistoryViewportResizeInsetsAccessoriesAndZeroDurationGlide() throws {
        let (window, host) = try history(height: 300, count: 30)
        defer { window.close() }
        let model = host.model, view = try XCTUnwrap(host.list.loomView), scroll = try XCTUnwrap(host.list.scrollElement)
        let initialStructural = view.structuralAnimation
        XCTAssertTrue(model.container === view && view.superview === window.contentView && view.enclosingChatHistoryModel === model && view.accessibilityRole() == .list)
        XCTAssertGreaterThan(scroll.maxScrollOffset, 100)
        host.surfaceAnimate(distance: 50, from: nil, duration: 0.5, timing: .easeInOut, completion: { _ in })
        XCTAssertTrue(host.hasActiveScrollGlide)
        host.surfaceAnimate(distance: 50, from: nil, duration: 0, timing: .linear, completion: { _ in })
        XCTAssertFalse(host.hasActiveScrollGlide)

        let slot = NSRect(x: 25, y: 16, width: 530, height: 460)
        model.projectedViewportFrame = slot
        view.frame = NSRect(x: slot.minX, y: slot.minY + 19, width: 520, height: 400)
        XCTAssertTrue(model.frame == NSRect(x: 0, y: 19, width: 520, height: 400) && model.twidgetViewport.size == NSSize(width: 520, height: 400) && view.bounds == NSRect(x: 0, y: 0, width: 520, height: 400))
        model.contentInsets = PlatformEdgeInsets(top: 48, left: 0, bottom: 56, right: 0)
        XCTAssertTrue(scroll.contentInsetTop == 48 && scroll.contentInsetBottom == 56 && view.structuralAnimation == initialStructural && host.hasPendingDrawnResizeRefresh)

        let accessory = LoomView(document: Document(nodes: [Node(kind: .group)]), frame: NSRect(x: 0, y: 0, width: 64, height: 24))
        model.addViewportAccessory(accessory, above: view)
        XCTAssertTrue(accessory.superview === window.contentView && accessory.enclosingChatHistoryModel === model && host.selectionOwns(accessory) && model.mountedViewportAccessories.first === accessory)

        view.setFrameSize(NSSize(width: 580, height: 340))
        XCTAssertTrue(model.frame == NSRect(x: 0, y: 19, width: 580, height: 340) && scroll.contentInsetBottom == 56)
        let passes = view.renderPasses
        host.surfaceLayout(frame: view.frame, insets: model.contentInsets)
        XCTAssertEqual(view.renderPasses, passes)
    }

    func testSeparatorGlassAndServiceItemResizeStayInSyncWithoutStalling() throws {
        applyMacEnglishStrings()
        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))
        let peer = makeChatTestChannel(id: peerId, title: "Service Layout", info: .group(.init(flags: [])))
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)
        let longTitle = "Very Long Forum Topic Title That Definitely Truncates On Narrow Windows"

        func runOffMain(_ work: @escaping () -> Void) {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async { work(); done.signal() }
            done.wait()
        }
        func drainPreparationQueue() {
            for _ in 0 ..< 4 {
                let done = expectation(description: "drain")
                ChatLoomHistorySeparatorItem.preparationQueue.async { DispatchQueue.main.async { done.fulfill() } }
                wait(for: [done], timeout: 15.0)
            }
        }

        let topicIndex = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_001)
        let topicEntry = ChatHistoryEntry.topicSeparator(topicIndex, .topic(1, .init(title: longTitle, icon: nil, iconColor: 0, isClosed: false)), .bubble, ChatHistoryEntryData())
        let sep = try XCTUnwrap(ChatLoomHistorySeparatorItem.make(NSSize(width: 300, height: 30), entry: topicEntry, interaction: interaction, presentation: theme))
        _ = sep.label(glass: true, ready: {})
        drainPreparationQueue()
        XCTAssertNotNil(sep.label(glass: true, ready: {}))

        let gate = DispatchSemaphore(value: 0)
        ChatLoomHistorySeparatorItem.preparationQueue.async { gate.wait() }
        runOffMain { _ = sep.makeSize(250, oldWidth: sep.oldWidth) }
        XCTAssertNotNil(sep.label(glass: true, ready: {}))
        runOffMain { _ = sep.makeSize(210, oldWidth: sep.oldWidth) }
        var ready2 = 0
        XCTAssertNotNil(sep.label(glass: true, ready: { ready2 += 1 }))
        gate.signal()
        drainPreparationQueue()
        XCTAssertGreaterThan(ready2, 0)
        let settled = sep.label(glass: true, ready: {})
        let ref = TextSystem.prepareSingleLine(.initialize(string: longTitle, color: theme.colors.text, font: .medium(theme.fontSize)), maxWidth: sep.kind.size(210, metrics: .current).dimension("text"))
        XCTAssertTrue(settled?.size == ref?.size && settled?.origins == ref?.origins)

        let dateEntry = ChatHistoryEntry.DateEntry(MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2), timestamp: 1_800_000_000), .bubble, theme, ChatHistoryEntryData())
        let dateItem = try XCTUnwrap(ChatLoomHistorySeparatorItem.make(NSSize(width: 600, height: 30), entry: dateEntry, interaction: interaction, presentation: theme))
        _ = dateItem.label(glass: true, ready: {})
        drainPreparationQueue()
        let initialRev = dateItem.layoutRevision
        for width in stride(from: CGFloat(420), through: 900, by: 20) {
            _ = dateItem.makeSize(width, oldWidth: dateItem.oldWidth)
            XCTAssertNotNil(dateItem.label(glass: true, ready: {}))
        }
        drainPreparationQueue()
        XCTAssertEqual(dateItem.layoutRevision, initialRev)

        func makeServiceOffMain(_ text: String, id: Int32, width: CGFloat, renderType: ChatItemRenderType) -> ChatLoomHistoryServiceItem? {
            var item: ChatLoomHistoryServiceItem?
            let action = TelegramMediaAction(action: .customText(text: text, entities: [], additionalAttributes: nil))
            let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [action], peers: SimpleDictionary([peerId: peer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let entry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(message), true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), nil, isFakeMessage: true))
            runOffMain { item = ChatLoomHistoryServiceItem.make(NSSize(width: width, height: 30), entry: entry, interaction: interaction, presentation: theme) }
            return item
        }
        let shortList = try XCTUnwrap(makeServiceOffMain("Alice joined the group", id: 1, width: 500, renderType: .list))
        let initialText = shortList.serviceText
        runOffMain { for w in stride(from: CGFloat(420), through: 660, by: 20) { _ = shortList.makeSize(w, oldWidth: shortList.oldWidth) } }
        XCTAssertTrue(shortList.serviceText === initialText)

        let texts = ["Alice joined the group", "A much longer service message describing a group title change from Old Project Name to New Super Long Project Name", "Line one\nLine two"]
        for renderType in [ChatItemRenderType.bubble, .list] {
            for (index, text) in texts.enumerated() {
                let item = try XCTUnwrap(makeServiceOffMain(text, id: Int32(10 + index), width: 660, renderType: renderType))
                for width: CGFloat in [660, 400, 240, 660] {
                    runOffMain { _ = item.makeSize(width, oldWidth: item.oldWidth) }
                    let fresh = try XCTUnwrap(makeServiceOffMain(text, id: Int32(10 + index), width: width, renderType: renderType))
                    XCTAssertEqual(item.height, fresh.height, accuracy: 0.01)
                    XCTAssertTrue(item.serviceText.host.size == fresh.serviceText.host.size && item.servicePill == fresh.servicePill && item.serviceText.host.origins == fresh.serviceText.host.origins)
                    guard case let .record(pill) = item.servicePill, let contours = pill["contours"]?.asList else { return XCTFail("Missing service pill") }
                    XCTAssertEqual(!contours.isEmpty, item.isBubbled)
                    if item.isBubbled {
                        XCTAssertEqual(item.serviceText.host.size.height, try XCTUnwrap(item.serviceText.host.origins.last).y + item.serviceText.host.lineHeight, accuracy: 0.01)
                    }
                }
            }
        }
    }

    func testSidebarLiveResizeOnlyMeasuresVisibleRowsPreservesAnchorAndSettlesFinalLayout() throws {
        applyMacEnglishStrings()
        let initialWidth: CGFloat = 600
        let finalWidth: CGFloat = 480
        let height: CGFloat = 500
        let count = 160
        let frame = NSMakeRect(0, 0, initialWidth, height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let group = try resizeConversation(id: 873, title: "Live Resize")
        let host = try historyHost(in: window, interaction: group.interaction)
        let model = host.model
        let view = try XCTUnwrap(host.list.loomView)
        let presentation = theme.new()

        let messages: [Message] = (1 ... count).reversed().map { id in
            let text: String
            switch id % 4 {
            case 0:
                text = "Message \(id) quick check."
            case 1:
                text = "Message \(id) discussing the sidebar resize layout behavior across multiple lines when the chat pane narrows."
            case 2:
                text = "Message \(id) with a longer paragraph that definitely wraps differently at six hundred points compared to four hundred eighty points, exercising text measurement, bubble height reflow, and scroll anchor stability during a live drag."
            default:
                text = "Message \(id) containing an extended multi-sentence explanation of how compact chat bubbles recalculate line breaks as the split view divider moves smoothly from six hundred down to four hundred eighty points without stalling the main thread or measuring off-screen history rows until the resize gesture completes."
            }
            return group.message(Int32(id), incoming: id % 3 != 0, text: text)
        }

        let rows = try messages.map { message -> ChatCompactTextItem in
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: cardEntry(message), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = item.makeSize(initialWidth)
            return item
        }
        let initialHeights = rows.map(\.height)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        view.updateNow()

        let anchorIndex = 48
        let anchor = model.list[anchorIndex]
        model.scroll(to: .center(id: anchor.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        view.updateNow()

        let initialVisible = model.visibleRows()
        XCTAssertTrue(NSLocationInRange(anchorIndex, initialVisible))
        XCTAssertGreaterThan(initialVisible.location, 10)
        XCTAssertLessThan(initialVisible.max, 120)
        let initialAnchorY = model.clipBounds.maxY - model.rectOf(item: anchor).maxY

        view.viewWillStartLiveResize()
        XCTAssertTrue(model.isLiveResizing)

        var maxRenderPassDelta = 0

        for step in 1 ... 120 {
            let width = initialWidth - CGFloat(step)
            let passesBefore = view.renderPasses
            view.setFrameSize(NSSize(width: width, height: height))
            maxRenderPassDelta = max(maxRenderPassDelta, view.renderPasses - passesBefore)

            if step == 60 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                XCTAssertTrue(host.hasPendingDrawnResizeRefresh)
                for index in 120 ..< count {
                    XCTAssertEqual(model.list[index].oldWidth, initialWidth)
                }
                let midVisible = model.visibleRows()
                XCTAssertGreaterThan(midVisible.length, 0)
                for index in midVisible.min ..< midVisible.max {
                    XCTAssertEqual(model.list[index].oldWidth, width)
                }
                XCTAssertEqual(model.clipBounds.maxY - model.rectOf(item: anchor).maxY, initialAnchorY, accuracy: 2.0)
                XCTAssertLessThanOrEqual(maxRenderPassDelta, 1)
            }
        }

        XCTAssertLessThanOrEqual(maxRenderPassDelta, 1)

        view.viewDidEndLiveResize()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        XCTAssertFalse(model.isLiveResizing)
        XCTAssertFalse(host.hasPendingDrawnResizeRefresh)

        var changedHeights = 0
        for (index, item) in model.list.enumerated() {
            XCTAssertEqual(item.oldWidth, finalWidth)
            let fresh = try XCTUnwrap(ChatCompactTextItem(NSSize(width: finalWidth, height: height), entry: cardEntry(messages[index]), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = fresh.makeSize(finalWidth)
            XCTAssertEqual(item.height, fresh.height, accuracy: 0.01)
            if abs(item.height - initialHeights[index]) > 0.5 {
                changedHeights += 1
            }
        }
        XCTAssertGreaterThan(changedHeights, 40)
        XCTAssertEqual(model.clipBounds.maxY - model.rectOf(item: anchor).maxY, initialAnchorY, accuracy: 2.0)
    }
}
