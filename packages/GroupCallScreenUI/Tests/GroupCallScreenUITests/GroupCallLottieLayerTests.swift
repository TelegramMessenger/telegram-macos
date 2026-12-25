import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import GroupCallScreenUI

final class GroupCallLottieLayerTests: XCTestCase {
    func testLayerOnlyTakesItsOwnSourcesAndKeepsImplicitAnimationsOff() {
        let layer = GroupCallLottieLayer()
        XCTAssertFalse(layer.playsMedia)
#if canImport(AppKit)
        XCTAssertTrue(layer.layer.actions?["contents"] is NSNull)
#endif
        XCTAssertEqual(LoomMediaSource("gcLottie:speak0:voice_chat_mute:last:120:1")?.identity, LoomMediaSource("gcLottie:speak0:voice_chat_unmute:play:120:2")?.identity)
        XCTAssertNotEqual(LoomMediaSource("gcLottie:speak0:voice_chat_mute:last:120:1")?.identity, LoomMediaSource("gcLottie:speak1:voice_chat_mute:last:120:1")?.identity)
        XCTAssertTrue("gcLottie:speak0".hasPrefix(GroupCallLottieLayer.prefix))
    }
}
