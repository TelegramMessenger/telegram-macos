import Foundation
import XCTest
@testable import ChatInputPanel

final class ChatDictationPCMTests: XCTestCase {
    func testSamplesDecodeLittleEndianOddTrailingAndSlices() {
        for (data, expected) in [
            (Data([0x00, 0x00, 0x01, 0x00, 0xff, 0xff, 0x00, 0x80, 0xff, 0x7f, 0x34, 0x12]), [Int16(0), 1, -1, .min, .max, 0x1234]),
            (Data(), []), (Data([0x7f]), []), (Data([0x02, 0x00, 0x09]), [2]),
            (Data([0xaa, 0xbb, 0x05, 0x00, 0x06, 0x00]).dropFirst(2), [5, 6]),
        ] { XCTAssertEqual(ChatDictationRecordingSource.samples(of: data), expected) }
    }
    func testDecimatorAveragesThreeSamplesAcrossCalls() {
        var decimator = ChatDictationPCMDecimator(), emitted: [Float] = []
        decimator.append([Int16(3), 6]) { emitted.append($0) }
        XCTAssertEqual(decimator.remaining, 2); XCTAssertEqual(emitted, [])
        decimator.append([Int16(9), .max, .max, .max, 1][...]) { emitted.append($0) }
        XCTAssertEqual(decimator.remaining, 1); XCTAssertEqual(emitted, [18 / (3 * 32768), Float(3 * Int32(Int16.max)) / (3 * 32768)])
    }
}
