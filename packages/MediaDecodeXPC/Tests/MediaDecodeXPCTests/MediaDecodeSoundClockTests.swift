@testable import MediaDecodeXPC
import XCTest

final class MediaDecodeSoundClockTests: XCTestCase {
    private func starts(_ parts: [(label: Int, count: Int)]) -> [Int] {
        var clock = MediaDecodeSoundClock(rate: 44100)
        return parts.indices.map { clock.place(parts[$0].label, count: parts[$0].count, following: $0 + 1 < parts.count ? parts[$0 + 1].label : nil) }
    }

    func testTheDelayOfTheResamplerLeavesNoHole() {
        XCTAssertEqual(starts([(0, 925), (941, 941), (1882, 940), (2822, 941)]), [0, 925, 1866, 2806])
        XCTAssertEqual(starts([(88200, 219), (88435, 941)]), [88200, 88419])
    }

    func testSamplesCutFromTheFirstPacketMoveItsStart() {
        XCTAssertEqual(starts([(0, 27), (1058, 1059), (2117, 1058)]), [1031, 1058, 2117])
        XCTAssertEqual(starts([(-287, 579), (595, 882), (1477, 882)]), [16, 595, 1477])
    }

    func testRealPausesStay() {
        XCTAssertEqual(starts([(0, 1000), (1000, 1000), (50000, 1000), (51000, 1000)]), [0, 1000, 50000, 51000])
        XCTAssertEqual(starts([(0, 1000), (44100, 1000)]), [0, 44100])
        XCTAssertEqual(starts([(5000, 1000), (6000, 1000), (3000, 1000)]), [5000, 6000, 3000])
        XCTAssertEqual(starts([(7, 100)]), [7])
    }
}
