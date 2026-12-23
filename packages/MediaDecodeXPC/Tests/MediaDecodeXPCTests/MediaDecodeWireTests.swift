import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeWireTests: XCTestCase {
    private func timingValues(audio: Bool = true, video: Bool = true, start: Double = 100, duration: Double = 2, codec: Int64 = 2) -> [Int64] {
        [audio ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), video ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), codec]
    }

    func testTimingWireValidation() {
        let value = MediaDecodeTiming(values: timingValues())
        XCTAssertEqual(value?.audio?.start, 100)
        XCTAssertEqual(value?.video?.duration, 2)
        XCTAssertEqual(value?.videoCodecName, "h264")
        XCTAssertNil(MediaDecodeTiming(values: timingValues(audio: false))?.audio)
        XCTAssertNil(MediaDecodeTiming(values: timingValues(video: false, codec: 0))?.video)
        for bad in [timingValues(start: .nan), timingValues(duration: .infinity), timingValues(duration: -1), [], timingValues(audio: false, video: false, codec: 0), timingValues(codec: 99)] {
            XCTAssertNil(MediaDecodeTiming(values: bad))
        }
    }

    func testLittleEndianWordsAndSlices() {
        let bytes = Data([8, 7, 6, 5, 4, 3, 2, 1, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
        let words: [Int64] = [0x0102030405060708, -1]
        XCTAssertEqual(MediaDecodeWire.encode(words), bytes)
        XCTAssertEqual(MediaDecodeWire.decode((Data([0]) + bytes).dropFirst(), count: 2), words)
        XCTAssertNil(MediaDecodeWire.decode(bytes.dropLast(), count: 2))
        XCTAssertNil(MediaDecodeWire.decode(Data(count: 17 * 8), count: 17))
    }

    func testAudioBootstrapAndVideoFrameRate() {
        let aspect = Int64(bitPattern: 1.0.bitPattern)
        let padding = [Int64](repeating: 0, count: 7)
        let audio: [Int64] = [0, 0, 44_100, 2, 1, 1, 0, aspect] + padding + [32768]
        let video: [Int64] = [1920, 1080, 0, 0, 1, 1, 0, aspect] + padding
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode(audio))?.frameRate, 0)
        let rate = Int64(bitPattern: 29.97.bitPattern)
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode(video + [rate]))?.frameRate, 29.97)
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(video + [Int64(bitPattern: Double.nan.bitPattern)])))
    }

    func testStreamDurationAndDisplayMatrix() throws {
        let base: [Int64] = [1920, 1080, 0, 0, 9009, 30000, 0, Int64(bitPattern: 1.0.bitPattern)]
        let video = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(base)))
        XCTAssertEqual(video.durationValue, 9009)
        XCTAssertEqual(video.durationTimescale, 30000)
        XCTAssertNil(video.displayMatrix)
        let matrix = [0.0, 1, -1, 0, 1080, 0].map { Int64(bitPattern: $0.bitPattern) }
        let rotated = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + matrix + [1])))
        XCTAssertEqual(rotated.displayMatrix?.tx, 1080)
        XCTAssertEqual(rotated.displayMatrix?.c, -1)
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + matrix + [0])))
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + Array(repeating: 0, count: 6) + [1])))
    }
}
