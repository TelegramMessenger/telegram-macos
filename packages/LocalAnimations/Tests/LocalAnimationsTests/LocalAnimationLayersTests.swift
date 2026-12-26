import LottiePlayer
import PlatformServices
import XCTest
@testable import LocalAnimations

final class LocalAnimationLayersTests: XCTestCase {
    private func source(_ image: String) throws -> LocalAnimationLayers.Source { try XCTUnwrap(LocalAnimationLayers.source(image), image) }

    func testOnlyAnimationsOfTheBundleAreClaimed() {
        XCTAssertNotNil(LocalAnimationLayers.source("lottie:monkey_unsee"))
        XCTAssertNotNil(LocalAnimationLayers.source("lottie:freeze_duck:once"))
        XCTAssertNil(LocalAnimationLayers.source("lottie:no_such_animation"))
        XCTAssertNil(LocalAnimationLayers.source("lottie:"))
        XCTAssertNil(LocalAnimationLayers.source("sticker:12345"))
        XCTAssertNil(LocalAnimationLayers.source("monkey_unsee"))
    }

    func testTheFlagsChooseThePolicyAndOtherwiseTheStickerDoes() throws {
        XCTAssertEqual(try source("lottie:monkey_unsee").policy, .once)
        XCTAssertEqual(try source("lottie:freeze_duck").policy, .onceEnd)
        XCTAssertEqual(try source("lottie:device_mac:recolor:31231").policy, .onceEnd)
        XCTAssertEqual(try source("lottie:global_autoremove").policy, .loop)
        XCTAssertEqual(try source("lottie:monkey_unsee:loop").policy, .loop)
        XCTAssertEqual(try source("lottie:global_autoremove:once").policy, .onceEnd)
        XCTAssertEqual(try source("lottie:global_autoremove:still").policy, .framesCount(1))
        XCTAssertEqual(try source("lottie:global_autoremove:still:once").policy, .onceEnd)
        for (flags, once, still, tinted) in [("", false, false, false), (":once", true, false, false), (":still", false, true, false), (":still:tint", false, true, true), (":once:still", true, false, false), (":loop:tint", false, false, true)] {
            let source = try source("lottie:global_autoremove" + flags)
            XCTAssertEqual([source.isOnce, source.isStill, source.isTinted], [once, still, tinted], flags)
        }
    }

    func testTheTintAndTheRecolorGoWhereTheMacPutsThem() throws {
        let tint = PlatformColor(red: 1, green: 0, blue: 0)
        XCTAssertEqual(try source("lottie:global_autoremove").colors(tint: tint), [])
        XCTAssertEqual(try source("lottie:global_autoremove:tint").colors(tint: tint), [LottieColor(keyPath: "", color: tint)])
        XCTAssertEqual(try source("lottie:global_autoremove:tint").colors(tint: nil), [])
        XCTAssertEqual(try source("lottie:global_autoremove:once").colors(tint: tint), [LottieColor(keyPath: "", color: tint)])
        XCTAssertEqual(try source("lottie:global_autoremove:still").colors(tint: tint), [])
        XCTAssertEqual(try source("lottie:global_autoremove:still:tint").colors(tint: tint), [LottieColor(keyPath: "", color: tint)])
        let recolored = try source("lottie:global_autoremove:recolor:16711680:Fill 1:Stroke 1").colors(tint: tint)
        XCTAssertEqual(recolored.map(\.keyPath), ["Fill 1", "Stroke 1"])
        XCTAssertEqual(recolored.map(\.color), [PlatformColor(rgb: 0xFF0000), PlatformColor(rgb: 0xFF0000)])
    }
}
