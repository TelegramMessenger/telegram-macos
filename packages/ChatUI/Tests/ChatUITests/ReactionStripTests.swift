import AppKit
import ChatCompactRows
import InlineStickerLayer
import InputDataUI
import Localization
import LoomUI
import TelegramCore
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

private final class ReactionStripContext: MediaModeTestContext, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment {
        var loomTheme = LoomTheme.light
        let icon = LoomImage(TestImages.named("Icon_Reactions_ShowMore")).precomposed()
        loomTheme.images = { $0 == "icon.reactionsShowMore" ? icon : nil }
        return LoomUIContext(theme: loomTheme, localize: { translate(key: $0, []) })
    }
    lazy var stubInlinePacks = InlineStickersContext(postbox: account.postbox, engine: engine)
    override var inlinePacksContext: InlineStickersContext { stubInlinePacks }
}

extension ChatHistoryMediaModeTests {
    func testReactionStripGridClickAndShowMoreLifecycle() throws {
        UITestBootstrap.install(); applyMacEnglishStrings()
        _ = TestImages.named("Icon_Reactions_ShowMore").setName("Icon_Reactions_ShowMore")
        let base = try sharedCardAccount()
        let context = ReactionStripContext(account: base.account, accountManager: base.accountManager)
        context.playbackWindow = Window(contentRect: NSMakeRect(100, 120, 400, 300), styleMask: [], backing: .buffered, defer: false)

        func makeStrip(count: Int, hint: Bool = false, add: @escaping (MessageReaction.Reaction, NSRect?) -> Void = { _, _ in }, reveal: @escaping () -> Void = {}) -> (Window, LoomView) {
            let width = ContextAddReactionsListView.width(for: count, maxCount: 7) + 20
            let text = hint ? ContextAddReactionsListView.premiumHint("Add an animation effect", width: width, openPremium: {}) : nil
            let rect = NSMakeRect(0, 0, width, 60 + (text.map { $0.frame.height + 4 } ?? 0))
            let list: [ContextReaction] = (0 ..< count).map { .custom(value: .custom(Int64(8000 + $0)), fileId: Int64(8000 + $0), nil, isSelected: $0 == 1) }
            let strip = ContextAddReactionsListView.make(frame: rect, context: context, list: list, add: { v, _, r in add(v, r) }, revealReactions: { _ in reveal() }, aboveText: text)
            let window = Window(contentRect: NSMakeRect(300, 300, rect.width, rect.height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = View(frame: rect); window.contentView?.addSubview(strip); strip.layoutSubtreeIfNeeded()
            return (window, strip)
        }
        func buttons(_ strip: LoomView, in window: NSWindow) -> [(label: String, frame: NSRect, selected: Bool, element: NSObject & NSAccessibilityProtocol)] {
            func collect(_ el: Any) -> [(String, NSRect, Bool, NSObject & NSAccessibilityProtocol)] {
                guard let node = el as? NSObject & NSAccessibilityProtocol else { return [] }
                let own = (node.accessibilityRole() == .button ? node.accessibilityLabel() : nil).map { [($0, strip.convert(window.convertFromScreen(node.accessibilityFrame()), from: nil), node.isAccessibilitySelected(), node)] } ?? []
                return own + (node.accessibilityChildren() ?? []).flatMap(collect)
            }
            return (strip.accessibilityChildren() ?? []).flatMap(collect)
        }

        for hint in [false, true] {
            var revealed = 0
            let (window, strip) = makeStrip(count: 7, hint: hint, reveal: { revealed += 1 }); defer { window.close() }
            let top = strip.frame.height - 60 - (hint ? 2 : 0), all = buttons(strip, in: window), cells = all.filter { $0.label != "More" }
            XCTAssertEqual(cells.map(\.frame), (0 ..< 7).map { NSMakeRect(CGFloat($0) * 40 + 11, top + 8, 37, 34) })
            XCTAssertEqual(all.first { $0.label == "More" }?.frame, NSMakeRect(297, top + 12, 26, 26))
            XCTAssertEqual(cells.map(\.selected), (0 ..< 7).map { $0 == 1 })
            if !hint {
                XCTAssertTrue(try XCTUnwrap(all.first { $0.label == "More" }).element.accessibilityPerformPress() && revealed == 1)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                let loading = try XCTUnwrap(buttons(strip, in: window).first { $0.label == "More" }).element
                XCTAssertFalse(loading.isAccessibilityEnabled()); _ = loading.accessibilityPerformPress(); XCTAssertEqual(revealed, 1)
                let host = try XCTUnwrap(strip.subviews.first)
                try XCTUnwrap(ContextAddReactionsListView.stickerFrameSource(for: strip)).revealDidStart()
                XCTAssertTrue(host.superview === strip.superview)
            }
        }

        var added: [(MessageReaction.Reaction, NSRect?)] = []
        let (window, strip) = makeStrip(count: 3, add: { added.append(($0, $1)) }); defer { window.close() }
        let cells = buttons(strip, in: window).filter { $0.label != "More" }
        XCTAssertTrue(cells.count == 3 && cells[1].element.accessibilityPerformPress())
        try XCTUnwrap(ContextAddReactionsListView.owner(of: strip)).invokeFirst()
        XCTAssertEqual(added.map(\.0), [.custom(8001), .custom(8000)])
        XCTAssertEqual(added.map(\.1), cells[0 ... 1].reversed().map { context.window.convertFromScreen($0.element.accessibilityFrame()) })
    }
}
