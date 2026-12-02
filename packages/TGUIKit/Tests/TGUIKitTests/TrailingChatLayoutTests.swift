import AppKit
import XCTest
import LoomUI
@testable import TGUIKit
@testable import LoomNative

private final class ChatView: View {
    let history = View(frame: .zero)
    let input = View(frame: .zero)
    var inputHeight: CGFloat = 50
    required init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(history)
        addSubview(input)
    }
    required convenience init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        history.frame = bounds
        input.frame = NSRect(x: 0, y: bounds.height - inputHeight, width: bounds.width, height: inputHeight)
    }
}

private final class Chat: ViewController {
    override func viewClass() -> AnyClass { ChatView.self }
    override func viewDidLoad() { super.viewDidLoad(); readyOnce() }
}

final class TrailingChatLayoutTests: XCTestCase {
    override func setUp() {
        TGUIKitTestBootstrap.install()
    }

    private func fixture(width: CGFloat) -> (Window, LoomSplitView, NavigationViewController, Chat, ViewController, NavigationTestClock) {
        let window = HeadlessNavigationWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 650), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let split = LoomSplitView(frame: window.contentView!.bounds)
        let clock = NavigationTestClock()
        split.canChangeState = false
        split.state = .dual
        let chat = Chat()
        let navigation = NavigationViewController(chat, window)
        split.addController(controller: navigation, proportion: SplitProportion(min: width, max: .greatestFiniteMagnitude))
        window.contentView = split
        let sidebar = ViewController()
        split.needsLayout = true
        split.layoutSubtreeIfNeeded()
        return (window, split, navigation, chat, sidebar, clock)
    }

    private func verify(_ split: LoomSplitView, _ chat: Chat, _ pane: ViewController, docked: Bool) throws {
        split.layoutSubtreeIfNeeded()
        guard pane.isLoaded(), let host = pane.view.superview else { return }
        if docked {
            XCTAssertTrue(host.isDescendant(of: chat.navigationController!.containerOf(chat)))
            let chatRect = chat.view.convert(chat.view.bounds, to: split)
            let sidebarRect = host.convert(host.bounds, to: split)
            XCTAssertEqual(chatRect.maxX, sidebarRect.minX, accuracy: 0.01)
        }
        let content = try XCTUnwrap(chat.view as? ChatView)
        XCTAssertEqual(content.history.frame.width, content.bounds.width, accuracy: 0.01)
        XCTAssertEqual(content.input.frame.width, content.bounds.width, accuracy: 0.01)
    }

    func testCompactDrawerDoesNotResizeChat() throws {
        let (window, split, navigation, chat, pane, clock) = fixture(width: 600)
        defer { withExtendedLifetime(navigation) { window.close() } }
        split.state = .minimisize
        split.setTrailing(controller: pane, width: 358, minimumLeadingWidth: 380, animated: true, overlayWhenNarrow: true, navigationOwner: chat)
        for _ in 0..<20 {
            clock.step(2, layout: split.layoutSubtreeIfNeeded)
            try verify(split, chat, pane, docked: false)
            XCTAssertEqual(chat.view.frame.width, 600, accuracy: 0.01)
        }
        let host = try XCTUnwrap(pane.view.superview)
        XCTAssertEqual(host.frame.width, 358)
        XCTAssertGreaterThan(host.frame.minX, 0)
    }

    func testPushingScreenKeepsDockedPaneInsideOutgoingChat() throws {
        let (window, split, navigation, chat, pane, _) = fixture(width: 1100)
        defer { window.close() }
        split.setTrailing(controller: pane, width: 358, minimumLeadingWidth: 380, overlayWhenNarrow: true, navigationOwner: chat)
        split.layoutSubtreeIfNeeded()
        try verify(split, chat, pane, docked: true)
        let host = try XCTUnwrap(pane.view.superview)
        let parent = try XCTUnwrap(host.superview)
        let info = Chat()
        navigation.push(info)
        split.setTrailing(controller: nil, width: 0, minimumLeadingWidth: 0, animated: true, navigationOwner: info)
        for _ in 0..<8 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
            split.layoutSubtreeIfNeeded()
            XCTAssertTrue(host.superview === parent)
            XCTAssertTrue(chat.view.isDescendant(of: navigation.containerOf(chat)))
            XCTAssertTrue(host.isDescendant(of: navigation.containerOf(chat)))
            XCTAssertEqual(chat.view.frame.width, 742, accuracy: 0.01)
            XCTAssertEqual(info.view.frame.width, 1100, accuracy: 0.01)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
    }
}
