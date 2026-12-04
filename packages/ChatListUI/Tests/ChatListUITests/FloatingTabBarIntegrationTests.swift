import AppKit
import XCTest
@testable import TGUIKit
import TelegramMedia
import TLottie
import LocalAnimations
import GZIP
@testable import ChatListUI

private final class TabAnimationTestRenderer: TLottieBridge, LottieRendererBridge {
    static func make(_ data: Data) -> TabAnimationTestRenderer? {
        let decoded = data.starts(with: [0x1f, 0x8b]) ? TGGUnzipData(data, 8 * 1024 * 1024) : data
        guard let decoded, let json = String(data: decoded, encoding: .utf8) else { return nil }
        return TabAnimationTestRenderer(json: json)
    }
}

final class FloatingTabBarIntegrationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testPeerListsComposeBottomPaddingWithTheirHeaderInsets() {
        let view = PeerListContainerView(frame: NSMakeRect(0, 0, 380, 700))
        var insets: [(top: CGFloat, bottom: CGFloat)] = []
        view.onListInsets = { top, bottom, _ in insets.append((top, bottom)) }
        view.listOverlay = NSView(frame: .zero)
        view.contentBottomInset = 64
        XCTAssertEqual(insets.last?.top, view.navigationHeight)
        XCTAssertEqual(insets.last?.bottom, 64)
        let count = insets.count
        view.contentBottomInset = 64
        XCTAssertEqual(insets.count, count)
        view.contentBottomInset = 0
        XCTAssertEqual(insets.last?.top, view.navigationHeight)
        XCTAssertEqual(insets.last?.bottom, 0)
    }

    func testFloatingOverlayClearsTheLastLoomRowAndResetsAfterRemoval() {
        let view = PeerListContainerView(frame: NSMakeRect(0, 0, 380, 700))
        var insets: [(top: CGFloat, bottom: CGFloat)] = []
        view.onListInsets = { top, bottom, _ in insets.append((top, bottom)) }
        view.listOverlay = NSView(frame: .zero)
        view.contentBottomInset = 64
        view.layoutBottomOverlay = { _, _ in NSMakeRect(20, 600, 340, 36) }
        view.updateBottomControls(size: view.frame.size, transition: .immediate)
        XCTAssertEqual(insets.last?.top, view.navigationHeight)
        XCTAssertEqual(insets.last?.bottom, 112)
        view.updateScrollerInset(animated: false)
        XCTAssertEqual(insets.last?.bottom, 112)
        view.layoutBottomOverlay = { _, _ in nil }
        view.updateBottomControls(size: view.frame.size, transition: .immediate)
        XCTAssertEqual(insets.last?.bottom, 64)
    }

    func testNonintersectingOverlayDoesNotAddLoomListPadding() {
        let view = PeerListContainerView(frame: NSMakeRect(0, 0, 380, 700))
        var bottom: CGFloat?
        view.onListInsets = { _, value, _ in bottom = value }
        view.listOverlay = NSView(frame: .zero)
        view.contentBottomInset = 64
        for rect in [NSMakeRect(20, 700, 340, 36), NSMakeRect(380, 600, 36, 36)] {
            view.layoutBottomOverlay = { _, _ in rect }
            view.updateBottomControls(size: view.frame.size, transition: .immediate)
            XCTAssertEqual(bottom, 64)
        }
        view.contentBottomInset = 0
        XCTAssertEqual(bottom, 0)
    }

    func testBottomControlsUseTheAreaAboveTheFloatingBar() {
        let view = PeerListContainerView(frame: NSMakeRect(0, 0, 380, 700))
        var bottomY: CGFloat?
        view.layoutBottomOverlay = { y, _ in
            bottomY = y
            return nil
        }
        view.contentBottomInset = 64
        XCTAssertEqual(bottomY, 636)
        view.contentBottomInset = 0
        XCTAssertEqual(bottomY, 700)
    }

    func testAnimatedTabReplacementKeepsItsBadgeControllerAndTitle() throws {
        let controller = ViewController()
        let badge = Node(View(frame: NSMakeRect(0, 0, 18, 18)))
        let first = TestImages.named("Icon_SearchField").precomposed()
        let second = TestImages.named("Icon_SearchClear").precomposed()
        let item = TabAnimatedItem(.tab_chats, image: first, selectedImage: first, controller: controller, subNode: badge)
        item.accessibilityTitle = "Chats"
        let replacement = try XCTUnwrap(item.withUpdatedImages(second, second) as? TabAnimatedItem)
        XCTAssertEqual(replacement.sticker, .tab_chats)
        XCTAssertTrue(replacement.controller === controller)
        XCTAssertTrue(replacement.subNode === badge)
        XCTAssertEqual(replacement.accessibilityTitle, "Chats")
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.004))
        }
        return condition()
    }

    func testSelectedTabPreviewStartsPlayingWithoutChangingColors() throws {
        let resource = TestImages.catalog.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/tgs/tab_chats.tgs")
        let data = try Data(contentsOf: resource)
        let previousRenderer = makeLottieRenderer
        makeLottieRenderer = { data, _, _ in TabAnimationTestRenderer.make(data) }
        let icon = TabAnimatedIconView(sticker: .tab_chats, animationData: data)
        let player: LottiePlayerView = icon
        defer {
            player.set(nil)
            makeLottieRenderer = previousRenderer
        }
        icon.setSelected(true, animated: false)
        XCTAssertTrue(waitUntil { player.currentState == .finished })
        let finalFrame = try XCTUnwrap(player.currentFrame)
        XCTAssertGreaterThan(finalFrame, 0)
        let colors = try XCTUnwrap(player.animation).colors
        icon.setSelected(true, animated: true)
        XCTAssertEqual(player.animation?.colors, colors)
        guard waitUntil({ player.currentFrame.map { $0 < finalFrame } ?? false }) else {
            XCTFail("The selected icon must restart playback after its static preview")
            return
        }
        let firstFrame = try XCTUnwrap(player.currentFrame)
        XCTAssertTrue(waitUntil { player.currentFrame.map { $0 > firstFrame } ?? false })
    }
}
