import XCTest
@testable import LottiePlayer

final class LottieMediaPolicyTests: XCTestCase {
    func testPlaybackFlagsPickThePlayPolicy() {
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: false, held: nil, from: nil, to: nil), .onceEnd)
        XCTAssertEqual(LottiePlayPolicy.media(loop: true, still: false, held: nil, from: nil, to: nil), .loop)
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: true, held: nil, from: nil, to: nil), .framesCount(1))
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: true, held: nil, from: 9999, to: nil), .toEnd(from: 9999))
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: false, held: nil, from: 12, to: nil), .toEnd(from: 12))
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: false, held: nil, from: nil, to: 40), .onceToFrame(40))
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: false, held: nil, from: 10, to: 30), .loopAt(firstStart: 10, range: 10 ... 30))
        XCTAssertEqual(LottiePlayPolicy.media(loop: false, still: false, held: nil, from: 30, to: 10), .loopAt(firstStart: 10, range: 10 ... 30))
    }

    func testAHeldFrameWinsOverEveryOtherFlag() {
        XCTAssertEqual(LottiePlayPolicy.media(loop: true, still: true, held: 7, from: 1, to: 20), .loopAt(firstStart: 7, range: 7 ... 7))
    }
}
