import Foundation
import XCTest
import TelegramMedia; import OnDeviceSpeech
@testable import ChatCompactRows

final class AudioWaveformPeaksTests: XCTestCase {
    private var ramp: Data {
        Data((0 ..< 41).flatMap { [UInt8(truncatingIfNeeded: $0 * 7), UInt8($0 % 3)] } + [0xEE])
    }

    func testWaveformPeaksMatchKnownAnswers() {
        let cases: [(Data, Int, [UInt16], UInt16)] = [
            (Data(), 5, [0, 0, 0, 0, 0], 0),
            (Data([0x01]), 2, [0, 0], 0),
            (Data([0x00, 0x80, 0xFF, 0xFF, 0x01, 0x00, 0x34, 0x12]), 3, [65535, 1, 4660], 65535),
            (Data([1, 0, 2, 0]), 4, [1, 0, 2, 0], 2),
            (ramp, 6, [547, 589, 652, 694, 736, 757], 757),
            ((Data([9, 9, 9]) + ramp).dropFirst(3), 6, [547, 589, 652, 694, 736, 757], 757),
        ]
        for (samples, count, peaks, maximum) in cases {
            let waveform = AudioWaveform(samples: samples, peak: 31)
            let result = ChatLoomDrawnAudioImages.waveformSamples(waveform, width: CGFloat(count * 4))
            XCTAssertEqual(result.peaks, peaks, "\(samples.count) bytes into \(count)")
            XCTAssertEqual(result.inverse, 1 / max(1, CGFloat(maximum)), "\(samples.count) bytes into \(count)")
        }
        let waveform = AudioWaveform(samples: ramp, peak: 31)
        for width in [CGFloat.zero, 3.99, .nan, .infinity] {
            XCTAssertEqual(ChatLoomDrawnAudioImages.waveformSamples(waveform, width: width).peaks, [])
        }
    }
}
