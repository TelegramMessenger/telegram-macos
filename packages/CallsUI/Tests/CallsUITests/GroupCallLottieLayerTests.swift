import Foundation
import LoomCompiler
import LoomApp; @testable import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import CallsUI

final class GroupCallLottieLayerTests: XCTestCase {
    func testLayerOnlyTakesItsOwnSourcesAndKeepsImplicitAnimationsOff() {
        let layer = GroupCallLottieLayer()
        XCTAssertFalse(layer.playsMedia)
#if canImport(AppKit)
        XCTAssertTrue(layer.layer.action(forKey: "contents") is NSNull)
#endif
        XCTAssertEqual(LoomMediaSource("gcLottie:speak0:voice_chat_mute:last:120:1")?.identity, LoomMediaSource("gcLottie:speak0:voice_chat_unmute:play:120:2")?.identity)
        XCTAssertNotEqual(LoomMediaSource("gcLottie:speak0:voice_chat_mute:last:120:1")?.identity, LoomMediaSource("gcLottie:speak1:voice_chat_mute:last:120:1")?.identity)
        XCTAssertTrue("gcLottie:speak0".hasPrefix(GroupCallLottieLayer.prefix))
    }

    func testAnIconReportsItsEndOnceKeepsItsPictureAndFollowsTheScale() throws {
        makeLottieRenderer = { _, _, _ in ThreeFrames() }
        LocalBundleResources.install(AnyAnimation())
        defer { makeLottieRenderer = nil }
        let icon = GroupCallLottieLayer()
        var style = Style(), ends = 0
        let page = LoomApplicationPage(id: "groupcall.lottie", document: try LoomCompiler.compile("""
            state mode = "follow"
            Media("gcLottie:speak:voice_chat_mute:\\(mode):48:0:#ffffff").frame(width: 48, height: 48)
            """), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 48, height: 48), layers: { style.image = $0.image; return icon }, trust: .app)
        page.startSources(); let view = try XCTUnwrap(page.platformView)
        var picture: LoomPixelImage? { icon.layer.sublayers?.last?.contents as! LoomPixelImage? }
        func play(_ mode: String?, scale: CGFloat = 1) throws {
            if let mode { page.set(["mode": .string(mode)]); style.image = "gcLottie:speak:voice_chat_mute:\(mode):48:0:#ffffff" }
            view.updateNow()
            icon.onPlaybackEvent = { _ in ends += 1 }
            icon.update(LoomMediaSlot(kind: .media, properties: style), size: CGSize(width: 48, height: 48), scale: scale, space: LoomRasterSpace.sRGB, theme: .light)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        try play(nil)
        XCTAssertEqual([picture?.width, ends], [48, 1])
        try play("wave")
        XCTAssertEqual(ends, 2)
        try play(nil, scale: 2)
        XCTAssertEqual(picture?.width, 96)
        let shown = picture
        try play("stop", scale: 2)
        XCTAssertTrue(picture === shown)
        try play("fresh", scale: 2)
        XCTAssertFalse(picture === shown)
        XCTAssertEqual([picture?.width, ends], [96, 3])
    }
}

private final class ThreeFrames: LottieRendererBridge {
    var hasTerminalFailure: Bool { false }
    var terminalFailureCheck: () -> Bool { { false } }
    func startFrame() -> Int32 { 0 }
    func endFrame() -> Int32 { 3 }
    func fps() -> Int32 { 60 }
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {}
    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool { true }
    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool { true }
}

private final class AnyAnimation: LocalBundleRemoteSource {
    func verifiedData(name: String, ext: String) -> Data? { ext == "tgs" ? Data(name.utf8) : nil }
    func availableData(name: String, ext: String) -> Signal<Data, NoError>? { .complete() }
}
