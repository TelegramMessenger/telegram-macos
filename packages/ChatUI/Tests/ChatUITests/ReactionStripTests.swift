import Foundation
import ChatHistoryModel
import InlineStickers
import InputDataUI
import Localization
import LoomUI
import TelegramCore
import TelegramUtils
import FoundationUtils; import Colors
import PlatformServices
#if canImport(AppKit)
import LoomAppKit
#endif
import XCTest
@testable import ChatMessageContent
@testable import ChatUI

private final class ReactionStripContext: MediaModeTestContext, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment {
        var loomTheme = LoomTheme.light
        let icon = try? makeChatTestImage(CGSize(width: 26, height: 26), gray: 0)
        loomTheme.images = { $0 == "icon.reactionsShowMore" ? icon : nil }
        return LoomUIContext(theme: loomTheme, localize: { translate(key: $0, []) })
    }
    lazy var stubInlinePacks = InlineStickersContext(engine: engine)
    override var inlinePacksContext: InlineStickersContext { stubInlinePacks }
}

extension ChatHistoryMediaModeTests {
    func testReactionStripGridClickAndShowMoreLifecycle() throws {
        UITestBootstrap.install(); applyMacEnglishStrings()
        let base = try sharedCardAccount()
        let context = ReactionStripContext(account: base.account, accountManager: base.accountManager)
        let parent = UITestBootstrap.window(size: CGSize(width: 400, height: 300), deferred: false)
        parent.setFrameOrigin(CGPoint(x: 100, y: 120))
        context.playbackWindow = parent
        defer { parent.close() }

        func makeStrip(count: Int, hint: Bool = false, add: @escaping (MessageReaction.Reaction, NSRect?) -> Void = { _, _ in }, reveal: @escaping () -> Void = {}) -> (TestWindow, LoomView) {
            let width = ContextAddReactionsListView.width(for: count, maxCount: 7) + 20
            let text = hint ? ContextAddReactionsListView.premiumHint("Add an animation effect", width: width, openPremium: {}) : nil
            let above: CGFloat = text.map { $0.frame.height + 4 } ?? 0; let rect = NSMakeRect(0, 0, width, 60 + above)
            let list: [ContextReaction] = (0 ..< count).map { (index: Int) -> ContextReaction in let id = Int64(8000 + index); return ContextReaction.custom(value: .custom(id), fileId: id, nil, isSelected: index == 1) }
            let strip = ContextAddReactionsListView.make(frame: rect, context: context, list: list, add: { v, _, r in add(v, r) }, revealReactions: { _ in reveal() }, aboveText: text)
            let window = UITestBootstrap.window(size: rect.size, deferred: false)
            window.setFrameOrigin(CGPoint(x: 300, y: 300))
            window.mount(strip)
            strip.layoutSubtreeIfNeeded()
            return (window, strip)
        }
        typealias Button = (label: String, frame: NSRect, selected: Bool, enabled: Bool, press: () -> Bool)
        func buttons(_ strip: LoomView, in window: TestWindow) -> [Button] {
            #if canImport(AppKit)
            func collect(_ el: Any) -> [Button] {
                guard let node = el as? NSObject & NSAccessibilityProtocol else { return [] }
                let own: [Button] = (node.accessibilityRole() == .button ? node.accessibilityLabel() : nil).map {
                    [($0, strip.convert(window.convertFromScreen(node.accessibilityFrame()), from: nil), node.isAccessibilitySelected(), node.isAccessibilityEnabled(), { node.accessibilityPerformPress() })]
                } ?? []
                return own + (node.accessibilityChildren() ?? []).flatMap(collect)
            }
            return (strip.accessibilityChildren() ?? []).flatMap(collect)
            #else
            return strip.subviews.compactMap { $0 as? LoomView }.flatMap { bar in
                bar.elements { $0.style.accessibilityRole == "button" }.map { element in
                    let frame = bar.rect(of: element)
                    return (element.style.accessibilityLabel, bar.convert(frame, to: strip), element.style.accessibilitySelected == true, !element.style.disabled,
                            { bar.click(at: CGPoint(x: frame.midX, y: frame.midY)) })
                }
            }
            #endif
        }

        for hint in [false, true] {
            var revealed = 0
            let (window, strip) = makeStrip(count: 7, hint: hint, reveal: { revealed += 1 }); defer { window.close() }
            let top = strip.frame.height - 60 - (hint ? 2 : 0), all = buttons(strip, in: window), cells = all.filter { $0.label != "More" }
            XCTAssertEqual(cells.map(\.frame), (0 ..< 7).map { NSMakeRect(CGFloat($0) * 40 + 11, top + 8, 37, 34) })
            XCTAssertEqual(all.first { $0.label == "More" }?.frame, NSMakeRect(297, top + 12, 26, 26))
            XCTAssertEqual(cells.map(\.selected), (0 ..< 7).map { $0 == 1 })
            if !hint {
                XCTAssertTrue(try XCTUnwrap(all.first { $0.label == "More" }).press() && revealed == 1)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                let loading = try XCTUnwrap(buttons(strip, in: window).first { $0.label == "More" })
                XCTAssertFalse(loading.enabled); _ = loading.press(); XCTAssertEqual(revealed, 1)
                let host = try XCTUnwrap(strip.subviews.first)
                try XCTUnwrap(ContextAddReactionsListView.stickerFrameSource(for: strip)).revealDidStart()
                XCTAssertTrue(host.superview === strip.superview)
            }
        }

        weak var released: ContextAddReactionsListView?
        try autoreleasepool {
            var added: [(MessageReaction.Reaction, NSRect?)] = []
            let (window, strip) = makeStrip(count: 3, add: { added.append(($0, $1)) })
            defer { window.close() }
            let cells = buttons(strip, in: window).filter { $0.label != "More" }
            XCTAssertTrue(cells.count == 3 && cells[1].press())
            released = try XCTUnwrap(ContextAddReactionsListView.owner(of: strip))
            released?.invokeFirst()
            XCTAssertEqual(added.map(\.0), [.custom(8001), .custom(8000)])
            XCTAssertEqual(added.map(\.1), cells[0 ... 1].reversed().map { context.window.convertFromScreen(window.convertToScreen(strip.convert($0.frame, to: nil))) })
            strip.setFrameSize(CGSize(width: 160, height: 72))
            XCTAssertEqual(strip.subviews.first?.frame.size, CGSize(width: 160, height: 72))
            XCTAssertEqual(buttons(strip, in: window).first { $0.label == "More" }?.frame.minX, 117)
            #if !canImport(AppKit)
            addTeardownBlock { [previous = LoomAppMenuHooks.context] in LoomAppMenuHooks.context = previous }
            LoomAppMenuHooks.context = { _ in context.loomUI.context }
            defer { LoomMenuPresenter.closeAll() }
            let event = parent.mouseEvent(.rightMouseDown, at: CGPoint(x: 100, y: 180))
            LoomMenuHost.present([ContextMenuItem("Reply", handler: {})], event: event, for: try XCTUnwrap(parent.contentHost), topWindow: window)
            XCTAssertTrue(strip.window != nil && strip.window !== window)
            #endif
        }
        let limit = Date(timeIntervalSinceNow: 2)
        while released != nil, Date() < limit {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            parent.showChanges()
        }
        XCTAssertNil(released)
    }

    func testWalletTransferArrivalReadStateLatchesOnceAndTracksUnread() throws {
        guard #available(macOS 10.15, *) else { return }
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(55))
        let animation = ChatWalletTransferAnimation(chatInteraction: ChatInteraction(chatLocation: .peer(peerId), context: try sharedCardAccount(), mode: .history), tableView: ChatLoomHistoryModel(), findTransferViews: { _, _ in [] })
        func msg(_ id: Int32, _ ts: Int32, incoming: Bool = true) -> EngineMessage {
            EngineMessage(makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: ts, flags: incoming ? [.Incoming] : []))
        }
        let now = Int32(Date().timeIntervalSince1970) + 60
        let old = msg(10, 100)
        XCTAssertNil(animation.arrivalRise(old))
        animation.updateOpenReadStates(nil)
        XCTAssertNil(animation.arrivalRise(old))
        animation.updateOpenReadStates { $0.id.id <= 5 }
        XCTAssertEqual([animation.arrivalRise(old), animation.arrivalRise(msg(5, 90)), animation.arrivalRise(msg(20, now)), animation.arrivalRise(msg(21, now, incoming: false))], [false, nil, true, nil])
        animation.updateOpenReadStates { _ in true }
        XCTAssertEqual(animation.arrivalRise(old), false)
    }
}
