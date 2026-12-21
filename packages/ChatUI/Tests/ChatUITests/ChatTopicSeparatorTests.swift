import AppKit
import HostedRows
import InAppSettings
import InputDataUI
import Postbox
import TelegramCore
import TelegramMediaResources
import XCTest
import LoomCore
import LoomUI
import ChatHistoryModel
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI

final class ChatTopicSeparatorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
    }

    func testDateHoverCounterAndThreadInsets() throws {
        applyMacEnglishStrings()
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))
        func source(_ thread: Int64, _ start: Int32) -> Value {
            ChatLoomDrawnDateHover.cacheSource(for: .peer(peerId: peer, fromId: nil, tags: nil, reactions: nil, threadId: thread, minDate: start, maxDate: 199))
        }
        let original = source(9_007_199_254_740_992, 100), current = source(9_007_199_254_740_993, 100)
        XCTAssertTrue(original != current && current != source(9_007_199_254_740_993, 101) && ChatLoomDrawnDateHover.cacheSource(for: nil) == .null)
        let policy = try XCTUnwrap(ChatLoomDrawnDateHover.makePolicy())
        policy.handle("hover", [.int(1), original, .double(100)])
        policy.handle("probeChecked", [.int(1), original, .double(100.3)])
        policy.handle("reply", [.int(1), original, .int(1), .double(101)])
        policy.handle("hover", [.int(1), current, .double(102)])
        XCTAssertEqual(policy.value(of: "displayed"), .null)
        policy.handle("probeChecked", [.int(1), current, .double(102.3)])
        policy.handle("reply", [.int(1), current, .int(4), .double(103)])
        policy.handle("prepareCounter", [.int(400), .int(62), .bool(false), .record(["dateInset": .int(40), "verticalDateInset": .int(120), "counterGap": .int(6)])])
        guard case let .record(plan)? = policy.value(of: "counterPlan") else { return XCTFail() }
        XCTAssertTrue(plan["width"]?.asDouble == 292 && plan["label"]?.asString == "(4 messages)")

        for state in [MonoforumUIState.horizontal, .vertical, .sidebar] {
            XCTAssertFalse(messageEntries([], monoforumState: state).contains { if case .topThreadInset = $0 { return true }; return false })
        }
        XCTAssertEqual(messageEntries([], addTopThreadInset: 24, monoforumState: .horizontal).compactMap { if case let .topThreadInset(h, _, _) = $0 { return h }; return nil }, [24])
    }
}

extension ChatHistoryMediaModeTests {
    func testLoomTopicMountKeepsOnePressTargetAndStickyHeader() throws {
        UITestBootstrap.install()
        TelegramUtilsHooks.install(.init(isLite: { _ in false }, topicFile: { _, _, _ in
            makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_300_002), resource: LocalBundleResource(name: NSImage.addTemplateName, ext: "", color: nil), mimeType: "bundle/jpeg", size: nil, attributes: [])
        }))
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))), context: context, mode: .history)
        var opened: [Int64] = []
        interaction.updateChatLocationThread = { if let id = $0 { opened.append(id) } }
        let frame = CGRect(x: 0, y: 0, width: 400, height: 34)
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame))
        func topic(_ title: String, _ id: Int64) throws -> ChatLoomHistoryTopicItem {
            try XCTUnwrap(ChatLoomHistorySeparatorItem.make(frame.size, entry: .topicSeparator(.absoluteLowerBound(), .topic(id, .init(title: title, icon: nil, iconColor: 0, isClosed: false)), .bubble, .init(nil, .init(monoforumState: .horizontal))), interaction: interaction, presentation: theme) as? ChatLoomHistoryTopicItem)
        }
        let item = try topic("Design Review", 17)
        let mount = try XCTUnwrap(ChatLoomHistoryTopicMount(item: item, frame: frame, floating: false, list: list))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = mount.view; defer { window.close() }
        func button(_ title: String) throws -> NSAccessibilityElement {
            try XCTUnwrap((mount.view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []).first { $0.accessibilityLabel() == title && $0.accessibilityRole() == .button })
        }
        let designBtn = try button("Design Review")
        XCTAssertTrue(item.viewClass() === LoomView.self && designBtn.accessibilityPerformPress() && opened == [17])
        mount.setHidden(true)
        XCTAssertTrue(mount.view.element(id: "topic-press") == nil && mount.view.element(id: "topic-line") != nil && (mount.view.accessibilityChildren() ?? []).isEmpty)
        mount.update(item: try topic("Handoff", 23), hidden: false)
        let handoffBtn = try button("Handoff")
        XCTAssertTrue(handoffBtn.accessibilityPerformPress() && opened == [17, 23])

        let headers = ChatLoomHistoryStickyHeaders()
        headers.setClasses(primary: nil, secondary: ChatLoomHistoryTopicItem.self)
        let viewport = View(frame: CGRect(x: 0, y: 0, width: frame.width, height: 120))
        list.view.frame = viewport.bounds; viewport.addSubview(list.view)
        let items = [HostedRowItem(frame.size), item]
        let geo = ChatLoomHistoryRows(offsets: [0, item.height], heights: [item.height, 200], listTop: 0, scrollOffset: 20, viewportHeight: 120, maxScrollOffset: 100)
        headers.layout(items: items, geometry: geo, list: list)
        let floatingView = try XCTUnwrap(viewport.subviews.last as? LoomView)
        XCTAssertTrue(viewport.subviews.count == 2 && floatingView !== list.view && list.hostedSeparatorIsHidden(item) && floatingView.element(id: "topic-glass") != nil && floatingView.element(id: "topic-line") == nil)
        headers.layout(items: items, geometry: geo, list: list)
        headers.updateWidth(440)
        XCTAssertTrue(viewport.subviews.last === floatingView && floatingView.frame.width == 440)
        headers.layout(items: items, geometry: ChatLoomHistoryRows(offsets: geo.offsets, heights: geo.heights, listTop: 0, scrollOffset: 0, viewportHeight: 120, maxScrollOffset: 100), list: list)
        XCTAssertTrue(viewport.subviews == [list.view] && !list.hostedSeparatorIsHidden(item))
    }
}
