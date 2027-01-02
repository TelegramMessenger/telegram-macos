import XCTest
import LiveCaptions

final class CaptionResamplerTests: XCTestCase {
    func testSoundRatesAndFilterHistoryCrossToRust() throws {
        for rate in [-1, 7_999, 192_001] { XCTAssertNil(CaptionResampler(inputRate: rate), "\(rate)") }
        let same = try XCTUnwrap(CaptionResampler(inputRate: CaptionResampler.outputRate))
        XCTAssertEqual(same.process(int16: Data()), [])
        XCTAssertEqual(same.process(int16: Data([0x11, 0x00, 0x40, 0x00, 0xc0, 0x42])[1 ..< 6]), [0.5, -0.5])
        let input = Data((0 ..< 1_920).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        let whole = try XCTUnwrap(CaptionResampler(inputRate: 48_000)).process(int16: input)
        let parts = try XCTUnwrap(CaptionResampler(inputRate: 48_000))
        let joined = parts.process(int16: input[0 ..< 722]) + parts.process(int16: input[722...])
        XCTAssertEqual(joined, whole)
        XCTAssertFalse(whole.isEmpty)
    }
}
