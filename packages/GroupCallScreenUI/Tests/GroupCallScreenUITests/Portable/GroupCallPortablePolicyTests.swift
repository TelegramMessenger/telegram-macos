import XCTest
@testable import GroupCallScreenUI

final class GroupCallPortablePolicyTests: XCTestCase {
    func testLottieRequestParsesAndComputesCacheKey() {
        let wave = GroupCallLottieRequest.parse("gcLottie:1:mic:wave:48:r7:accent")
        XCTAssertEqual(
            wave,
            GroupCallLottieRequest(sticker: "mic", mode: "wave", side: 48, run: "r7", tintName: "accent")
        )
        XCTAssertEqual(wave?.bundleCacheKey, "micr7")

        let resume = GroupCallLottieRequest.parse("gcLottie:1:mic:resume:48:r9:text")
        XCTAssertEqual(resume?.bundleCacheKey, "micr9")

        let follow = GroupCallLottieRequest.parse("gcLottie:1:mic:follow:48:r9:text")
        XCTAssertEqual(follow?.bundleCacheKey, "mic")

        XCTAssertNil(GroupCallLottieRequest.parse("gcLottie:1:mic:follow:abc:r9:text"))
        XCTAssertNil(GroupCallLottieRequest.parse("gcLottie:1:mic:follow:48:r9"))
        XCTAssertNil(GroupCallLottieRequest.parse("other:1:mic:follow:48:r9:text"))
    }

    func testVideoPauseStateMatchesOcclusionAndCoverageTransitions() {
        var state = GroupVideoPauseState()
        XCTAssertNil(state.update(isOccluded: false))
        XCTAssertEqual(state.update(isCovered: true), true)
        XCTAssertNil(state.update(isOccluded: true))
        XCTAssertNil(state.update(isCovered: false))
        XCTAssertEqual(state.update(isOccluded: false), false)
        XCTAssertEqual(state.update(isCovered: true), true)
        XCTAssertEqual(state.update(isCovered: false), false)
    }

    func testWindowFramePolicySnapsToBackingScaleGrid() {
        let retina = GroupCallWindowFramePolicy.centeredOrigin(
            screenMinX: 100,
            screenMinY: 50,
            screenWidth: 1001,
            screenHeight: 701,
            windowWidth: 400,
            windowHeight: 300,
            backingScale: 2
        )
        XCTAssertEqual(retina.x, 400.5, accuracy: 1e-9)
        XCTAssertEqual(retina.y, 250.5, accuracy: 1e-9)

        let oneX = GroupCallWindowFramePolicy.centeredOrigin(
            screenMinX: 0,
            screenMinY: 0,
            screenWidth: 1001,
            screenHeight: 701,
            windowWidth: 400,
            windowHeight: 300,
            backingScale: 1
        )
        XCTAssertEqual(oneX.x, 300, accuracy: 1e-9)
        XCTAssertEqual(oneX.y, 200, accuracy: 1e-9)
    }
}
