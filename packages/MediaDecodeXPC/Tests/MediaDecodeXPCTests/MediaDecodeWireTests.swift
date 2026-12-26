import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeWireTests: XCTestCase {
    private func timingValues(audio: Bool = true, video: Bool = true, start: Double = 100, duration: Double = 2, codec: Int64 = 2) -> [Int64] {
        [audio ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), video ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), codec]
    }

    func testMetadataSourceUsesOnlyLowercaseASCIILettersAndDigits() {
        let snapshot = URL(fileURLWithPath: "/snapshot.mp4")
        for ext in ["", "../bad", "m4a?x", "MP4", "é", "a\0b", "mp4", "m4a"] {
            let expected = ["mp4", "m4a"].contains(ext) ? ext : ""
            XCTAssertEqual(MediaDecodeMetadataProbe.assetURL(fileExtension: ext) { value in
                XCTAssertEqual(value, expected)
                return snapshot
            }, snapshot)
            XCTAssertEqual(MediaDecodeMetadataProbe.assetURL(fileExtension: ext) { _ in nil }.absoluteString, "tgmedia://local/media." + expected)
        }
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
        XCTAssertEqual(MediaDecodeWire.decode(MediaDecodeWire.encode([.min, .max]), count: 2), [.min, .max])
        XCTAssertNil(MediaDecodeWire.decode(bytes.dropLast(), count: 2))
        XCTAssertNil(MediaDecodeWire.decode(bytes + Data([0]), count: 2))
        XCTAssertNil(MediaDecodeWire.decode(Data(count: 17 * 8), count: 17))
    }

    func testAudioBootstrapAndVideoFrameRate() {
        let fields: [Int64] = [1, 1, 0, MediaDecodeWire.word(1)] + Array(repeating: 0, count: 7)
        for bootstrap: Int64 in [0, 32768] {
            let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 44_100, 2] + fields + [bootstrap]))
            XCTAssertEqual(info?.frameRate, 0)
            XCTAssertEqual(info?.sampleRate, 44_100)
            XCTAssertEqual(info?.channels, 2)
        }
        let video = [1920, 1080, 0, 0] + fields
        for rate in [0, 7.5, 24, 29.97, 30, 1000] {
            XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode(video + [MediaDecodeWire.word(rate)]))?.frameRate, rate)
        }
        for rate in [Double.nan, .infinity, -.infinity, -1, 1001] {
            XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(video + [MediaDecodeWire.word(rate)])))
        }
    }

    func testStreamInfoBounds() throws {
        let aspect = MediaDecodeWire.word(1)
        XCTAssertNil(MediaDecodeInfo(wire: Data()))
        for track: [Int64] in [[16385, 1080, 0, 0], [0, 0, 192001, 2], [0, 0, 48000, 3]] {
            XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(track + [1, 1, 0, aspect])))
        }
        let limit = Int64(Int32.max) * 1000
        for track: [Int64] in [[1920, 1080, 0, 0], [0, 0, 48000, 2]] {
            let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(track + [limit, 1000, 0, aspect])))
            XCTAssertEqual(info.durationValue, limit)
            XCTAssertEqual(info.durationTimescale, 1000)
            for duration: [Int64] in [[1, 0], [-1, 1], [.max, 1], [Int64(Int32.max) + 1, 1], [limit + 1, 1000]] {
                XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(track + duration + [0, aspect])))
            }
        }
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

    func testStreamInfoFromValuesMatchesWireDecoding() throws {
        let matrix = [0.0, 1, -1, 0, 1080, 0].map(MediaDecodeWire.word)
        let base: [Int64] = [1920, 1080, 0, 0, 9009, 30000, 0, MediaDecodeWire.word(1)]
        let samples: [[Int64]] = [
            base,
            base + matrix + [1],
            base + matrix + [1, MediaDecodeWire.word(29.97)],
            [0, 0, 48_000, 2, 1000, 1000, 0, MediaDecodeWire.word(1)] + Array(repeating: 0, count: 8)
        ]
        for values in samples {
            let direct = try XCTUnwrap(MediaDecodeInfo(values: values))
            let wired = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(values)))
            XCTAssertEqual(direct.width, wired.width)
            XCTAssertEqual(direct.height, wired.height)
            XCTAssertEqual(direct.sampleRate, wired.sampleRate)
            XCTAssertEqual(direct.channels, wired.channels)
            XCTAssertEqual(direct.durationValue, wired.durationValue)
            XCTAssertEqual(direct.durationTimescale, wired.durationTimescale)
            XCTAssertEqual(direct.frameRate, wired.frameRate)
            XCTAssertEqual(direct.displayMatrix?.tx, wired.displayMatrix?.tx)
        }
        for count in [0, 7, 9, 14, 17] {
            XCTAssertNil(MediaDecodeInfo(values: Array(repeating: 0, count: count)))
        }
    }
}
