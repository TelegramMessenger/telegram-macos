@testable import ChatUI
import Foundation
import XCTest
import TelegramMedia; import OnDeviceSpeech

final class AudioWaveformPeaksTests: XCTestCase {
    func testWaveformLevelsMatchKnownAnswers() {
        let ramp = Data((0 ..< 41).flatMap { [UInt8(truncatingIfNeeded: $0 * 7), UInt8($0 % 3)] } + [0xEE])
        let levels: [UInt16] = (0 ..< 41).map { (index: UInt16) in index * 7 % 256 + index % 3 * 256 }
        let cases: [(Data, [UInt16], UInt16)] = [
            (Data(), [], 0),
            (Data([0x01]), [], 0),
            (Data([0x00, 0x80, 0xFF, 0xFF, 0x01, 0x00, 0x34, 0x12]), [32768, 65535, 1, 4660], 65535),
            (ramp, levels, 757),
            ((Data([9, 9, 9]) + ramp).dropFirst(3), levels, 757),
        ]
        for (samples, levels, maximum) in cases {
            let result = ChatLoomDrawnAudioImages.waveformLevels(AudioWaveform(samples: samples, peak: 31))
            XCTAssertEqual(result.samples, levels, "\(samples.count) bytes")
            XCTAssertEqual(result.maximum, maximum, "\(samples.count) bytes")
        }
    }
}
