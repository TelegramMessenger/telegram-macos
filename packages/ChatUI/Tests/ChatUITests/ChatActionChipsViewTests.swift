import XCTest
import AppKit
import TGUIKit
import ChatModeTypes
@testable import ChatUI

final class ChatActionChipsViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private var tapped: [String] = []

    private func chip(_ id: String, _ title: String, icon: String = "", style: ChatCustomActionChip.Style, running: Bool = false) -> ChatCustomActionChip {
        return ChatCustomActionChip(id: id, title: title, icon: icon, style: style, isRunning: running, tap: { [weak self] _ in
            self?.tapped.append(id)
        }, menu: { _ in
            return [ContextMenuItem("Edit")]
        })
    }

    private func chips() -> [ChatCustomActionChip] {
        return [
            chip("summary", "Summary", icon: "📝", style: .pinned),
            chip("missed", "What did I miss", icon: "📬", style: .suggested, running: true),
            chip("long", String(repeating: "Very long shortcut title ", count: 6), style: .pinned),
            chip("add", "New shortcut", style: .add)
        ]
    }

    private func chipViews(_ view: ChatActionChipsView) -> [Control] {
        let scroll = view.subviews.compactMap { $0 as? NSScrollView }.first
        let document = scroll?.documentView
        return (document?.subviews ?? []).compactMap { $0 as? Control }.sorted { $0.frame.minX < $1.frame.minX }
    }

    func testChipsLayOutInOneRowWithTheAddChipLast() {
        let view = ChatActionChipsView(frame: NSMakeRect(0, 0, 360, ChatActionChipsView.height))
        view.update(chips(), animated: false)
        view.layout()
        let views = chipViews(view)
        XCTAssertEqual(views.count, 4)
        for (left, right) in zip(views, views.dropFirst()) {
            XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX, "chips never overlap")
            XCTAssertEqual(left.frame.midY, right.frame.midY, "chips share one row")
        }
        let add = views[3]
        XCTAssertEqual(add.frame.width, add.frame.height, "+ is a round chip")
        XCTAssertLessThanOrEqual(views[2].frame.width, 260, "a long title is truncated")
        XCTAssertTrue(views.allSatisfy { $0.frame.minY >= 0 && $0.frame.maxY <= ChatActionChipsView.height })
        let document = view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView
        XCTAssertGreaterThan(document?.frame.width ?? 0, view.frame.width, "the row scrolls when chips don't fit")
        XCTAssertNotNil(views[1].layer?.animation(forKey: "running"), "a running shortcut pulses")
        XCTAssertNil(views[0].layer?.animation(forKey: "running"))
    }

    func testUpdatesReuseChipsAndDropRemovedOnes() {
        let view = ChatActionChipsView(frame: NSMakeRect(0, 0, 600, ChatActionChipsView.height))
        view.update(chips(), animated: false)
        let summary = chipViews(view).first
        view.update([chip("summary", "Summary", icon: "📝", style: .pinned), chip("add", "New shortcut", style: .add)], animated: false)
        let views = chipViews(view)
        XCTAssertEqual(views.count, 2)
        XCTAssertTrue(views.first === summary, "an unchanged chip keeps its view")
        XCTAssertNil(views.first?.layer?.animation(forKey: "running"))
    }

    func testRendersForReview() throws {
        guard let path = ProcessInfo.processInfo.environment["CHIPS_SNAPSHOT"] else {
            throw XCTSkip("set CHIPS_SNAPSHOT to a PNG path to render the chips")
        }
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 440, 80), styleMask: [.borderless], backing: .buffered, defer: false)
        let container = NSView(frame: window.contentLayoutRect)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.93, green: 0.95, blue: 0.97, alpha: 1).cgColor
        window.contentView = container
        let view = ChatActionChipsView(frame: NSMakeRect(10, 20, 420, ChatActionChipsView.height))
        container.addSubview(view)
        view.update(Array(chips().prefix(2)) + [chips()[3]], animated: false)
        view.layout()
        container.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in: container.bounds))
        container.cacheDisplay(in: container.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
