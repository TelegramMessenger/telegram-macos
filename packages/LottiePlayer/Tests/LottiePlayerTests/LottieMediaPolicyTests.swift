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

    func testFrameModeMatchesPlayPolicy() {
        let cases: [(LottiePlayPolicy, Bool, String)] = [
            (.loop, false, "loop"),
            (.loop, true, "still"),
            (.loopAt(firstStart: nil, range: 3 ... 9), false, "loop:from=3:to=9"),
            (.once, false, "once:end=first"),
            (.onceEnd, false, "once:end=last"),
            (.toEnd(from: 4), false, "once:from=4:end=last"),
            (.toStart(from: 4), false, "once:end=first"),
            (.framesCount(1), false, "still"),
            (.framesCount(5), false, "once:to=4:end=last"),
            (.onceToFrame(8), false, "once:to=8:end=last"),
            (.playCount(2), false, "once:count=2:end=first"),
            (.playCount(0), false, "still"),
        ]
        for (policy, still, expected) in cases {
            XCTAssertEqual(policy.frameMode(still: still), expected)
        }
    }
}
