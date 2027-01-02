import Foundation
import LocalAnimations
import LoomCompiler
import LoomApp; import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import ChatListUI

private final class OneFrame: LottieRendererBridge {
    var hasTerminalFailure: Bool { false }
    var terminalFailureCheck: () -> Bool { { false } }
    func startFrame() -> Int32 { 0 }
    func endFrame() -> Int32 { 1 }
    func fps() -> Int32 { 60 }
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {}

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        pixels.indices.forEach { pixels[$0] = 255 }
        return true
    }

    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderFrameIfPossible(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

private final class AnyAnimation: LocalBundleRemoteSource {
    func verifiedData(name: String, ext: String) -> Data? { ext == "tgs" ? Data(name.utf8) : nil }
    func availableData(name: String, ext: String) -> Signal<Data, NoError>? { .complete() }
}

final class MainTabStillIconTests: ChatListTestCase {
    private var view: (any LoomPageView)?
    private var element: Element?

    override func setUp() {
        super.setUp()
        makeLottieRenderer = { _, _, _ in nil }
    }

    override func tearDown() {
        makeLottieRenderer = nil
        view = nil
        super.tearDown()
    }

    private func host(_ icon: MainTabLottieLayer) throws {
        let view = LoomPlatformView.openPage(
            document: try LoomCompiler.compile("""
            state selected = false
            Media("tab").color(selected ? "accent" : "text").frame(width: 48, height: 48)
            """),
            context: LoomUIContext(theme: .light, localize: { $0 }),
            frame: CGRect(x: 0, y: 0, width: 48, height: 48),
            layers: { [weak self] in
                self?.element = $0
                return icon
            },
            trust: .app)
        view.updateNow()
        self.view = view
    }

    private func picture(_ icon: MainTabLottieLayer) -> LoomPixelImage? { icon.layer.contents as! LoomPixelImage? }

    private func run(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            view?.updateNow()
        }
    }

    func testEveryTabKeepsAnIconWhileItsAnimationCannotBeDrawn() throws {
        for sticker in [LocalAnimatedSticker.tab_contacts, .tab_calls, .tab_chats, .tab_news, .tab_settings] {
            let icon = MainTabLottieLayer(sticker: sticker)
            try host(icon)
            XCTAssertNil(picture(icon))
            run(5) { icon.isStill }
            XCTAssertNotNil(picture(icon), sticker.rawValue)
        }
    }

    func testTheStillIconTakesTheColorOfTheSelectedTabAtOnce() throws {
        let icon = MainTabLottieLayer(sticker: .tab_chats)
        try host(icon)
        run(5) { icon.isStill }
        let before = try XCTUnwrap(picture(icon))
        view?.runtime.set("selected", .bool(true))
        view?.updateNow()
        XCTAssertFalse(try XCTUnwrap(picture(icon)) === before)
    }

    func testTheIconIsDrawnAgainForAnotherScale() throws {
        makeLottieRenderer = { _, _, _ in OneFrame() }
        LocalBundleResources.install(AnyAnimation())
        let icon = MainTabLottieLayer(sticker: .tab_chats)
        try host(icon)
        view = nil
        for scale in [1, 2, 1] {
            icon.arrange(try XCTUnwrap(element), size: CGSize(width: 48, height: 48), scale: CGFloat(scale), theme: .light)
            run(5) { self.picture(icon)?.width == 48 * scale }
            XCTAssertEqual(picture(icon)?.width, 48 * scale)
        }
    }

    func testTheAnimationIsShownWithoutTheStillIcon() throws {
        makeLottieRenderer = { _, _, _ in OneFrame() }
        LocalBundleResources.install(AnyAnimation())
        let icon = MainTabLottieLayer(sticker: .tab_chats)
        try host(icon)
        run(5) { self.picture(icon) != nil }
        XCTAssertFalse(icon.isStill)
        let drawn = try XCTUnwrap(picture(icon))
        run(MainTabLottieLayer.patience + 0.2)
        XCTAssertFalse(icon.isStill)
        XCTAssertEqual(picture(icon)?.width, drawn.width)
    }
}
