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
}
