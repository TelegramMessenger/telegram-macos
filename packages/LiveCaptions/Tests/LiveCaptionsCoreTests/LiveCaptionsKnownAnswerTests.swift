import CommonCrypto
import XCTest
@testable import LiveCaptions
@testable import LiveCaptionsCore
@testable import LiveCaptionsServer

private func sha256(_ bytes: [UInt8]) -> String {
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    _ = CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
    return digest.map { String(format: "%02x", $0) }.joined()
}

private func littleEndianBytes(_ floats: [Float]) -> [UInt8] {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(floats.count * 4)
    for value in floats {
        let bits = value.bitPattern
        bytes.append(UInt8(truncatingIfNeeded: bits))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 8))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 16))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 24))
    }
    return bytes
}

private func fingerprint(_ floats: [Float]) -> String {
    return "\(floats.count) \(sha256(littleEndianBytes(floats)))"
}

private func bitPatterns(_ floats: [Float]?) -> [UInt32]? {
    return floats?.map(\.bitPattern)
}

final class CaptionResamplerKnownAnswerTests: XCTestCase {
    func testInt16DecodingKeepsTheBaseOutput() {
        XCTAssertEqual(CaptionResampler.floats(fromInt16: Data()), [])
        XCTAssertEqual(CaptionResampler.floats(fromInt16: Data([0x7f])), [])
        XCTAssertEqual(bitPatterns(CaptionResampler.floats(fromInt16: Data([0x00, 0x80, 0xff, 0x7f, 0xff, 0xff, 0x01, 0x00, 0x00, 0x00, 0x42]))), [0xbf800000, 0x3f7ffe00, 0xb8000000, 0x38000000, 0x00000000])
        let data = speechLikeInt16(count: 4_801, rate: 48_000)
        XCTAssertEqual(fingerprint(CaptionResampler.floats(fromInt16: data)), "4801 f83515bc8d8f639bfe9a67d2fa9e20d8c806a54c7e0c98a8774c525c92c0295d")
        XCTAssertEqual(fingerprint(CaptionResampler.floats(fromInt16: data[1 ..< data.count])), "4800 19d4fba0e472914a986a168853d6bbf341b4aa8d8f1f73714eec37a20c966741")
        XCTAssertEqual(fingerprint(CaptionResampler.floats(fromInt16: data[2 ..< 1_002])), "500 d61414ed2102e7ccdee4087efb01d88b8d1392ea344f9b0773497aaa6b5e3feb")
    }

    func testUnfilteredRatesKeepTheBaseOutput() throws {
        for (rate, expected) in [(8_000, "3272 8b61883f3d5246645b46700f6d49d5feea65a7d1852802e6c2171a7bde11c81a"),
                                 (16_000, "3237 c5eb27c31c895d7fb9b19b4be354b18196826235f20e8988e1c3862bf04dc214")] {
            let input = speechLikeInt16(count: rate / 5 + 37, rate: rate)
            for size in [rate / 100 * 2, 6, 2_002] {
                XCTAssertEqual(try fingerprint(resampledPackets(input, rate: rate, size: size)), expected, "\(rate) / \(size)")
            }
        }
    }

    func testRejectedRatesAndEmptyInput() {
        XCTAssertNil(CaptionResampler(inputRate: 7_999))
        XCTAssertNil(CaptionResampler(inputRate: 192_001))
        var resampler = CaptionResampler(inputRate: 44_100)!
        XCTAssertEqual(resampler.process(int16: Data()), [])
        XCTAssertEqual(resampler.process([]), [])
        XCTAssertEqual(resampler.process(int16: Data([1])), [])
        var decimator = CaptionResampler(inputRate: 48_000)!
        XCTAssertEqual(decimator.process([0.5]), [])
    }
}

final class LiveCaptionsXPCKnownAnswerTests: XCTestCase {
    private let specials: [Float] = [0, -0.0, 1, -1, 2, -2, 0.5, .infinity, -.infinity, .nan, .leastNonzeroMagnitude, -.leastNonzeroMagnitude, .greatestFiniteMagnitude, 1.0000001, -0.99999994]

    func testEncodingWritesNativeLittleEndianFloats() {
        XCTAssertEqual(LiveCaptionsXPCInterface.encode([]), Data())
        XCTAssertEqual([UInt8](LiveCaptionsXPCInterface.encode(specials)), littleEndianBytes(specials))
        XCTAssertEqual([UInt8](LiveCaptionsXPCInterface.encode([1, -0.5])), [0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0xbf])
    }

    func testDecodingClampsAndRejectsBadSizes() {
        let encoded = LiveCaptionsXPCInterface.encode(specials)
        XCTAssertEqual(bitPatterns(LiveCaptionsXPCInterface.decode(encoded)), [0x00000000, 0x80000000, 0x3f800000, 0xbf800000, 0x3f800000, 0xbf800000, 0x3f000000, 0x00000000, 0x00000000, 0x00000000, 0x00000001, 0x80000001, 0x3f800000, 0x3f800000, 0xbf7fffff])
        var shifted = Data([0xaa])
        shifted.append(encoded)
        XCTAssertEqual(bitPatterns(LiveCaptionsXPCInterface.decode(shifted[1...])), bitPatterns(LiveCaptionsXPCInterface.decode(encoded)))
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data()), [])
        for size in [1, 2, 3, 5, 7, 4 * LiveCaptionsXPCInterface.maximumAppendSamples + 1, 4 * LiveCaptionsXPCInterface.maximumAppendSamples + 4] {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(Data(repeating: 0x3f, count: size)), "\(size)")
        }
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(repeating: 0x3e, count: 4 * LiveCaptionsXPCInterface.maximumAppendSamples))?.count, LiveCaptionsXPCInterface.maximumAppendSamples)
        let random = Data(pseudoRandomBytes(count: 4_000, seed: 11))
        XCTAssertEqual(fingerprint(LiveCaptionsXPCInterface.decode(random) ?? []), "1000 39660a02adab8dcf79d946afa6c3b45ea7a3dbd7e7a68f2ae2fabb40b74c7430")
    }
}

final class LiveCaptionsServiceReadTests: XCTestCase {
    func testReadReturnsRegularFilesWithinTheLimitOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("captions-read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = pseudoRandomBytes(count: 9_437_185, seed: 13)
        let file = directory.appendingPathComponent("model")
        try Data(bytes).write(to: file)
        XCTAssertEqual(LiveCaptionsServiceSession.read(try FileHandle(forReadingFrom: file), limit: bytes.count).map { [UInt8]($0) }, bytes)
        XCTAssertNil(LiveCaptionsServiceSession.read(try FileHandle(forReadingFrom: file), limit: bytes.count - 1))
        let small = directory.appendingPathComponent("small")
        try Data([9]).write(to: small)
        XCTAssertEqual(LiveCaptionsServiceSession.read(try FileHandle(forReadingFrom: small), limit: 1).map { [UInt8]($0) }, [9])
        let empty = directory.appendingPathComponent("empty")
        try Data().write(to: empty)
        XCTAssertNil(LiveCaptionsServiceSession.read(try FileHandle(forReadingFrom: empty), limit: 10))
        let pipe = Pipe()
        pipe.fileHandleForWriting.write(Data([1, 2, 3]))
        XCTAssertNil(LiveCaptionsServiceSession.read(pipe.fileHandleForReading, limit: 10))
        XCTAssertNil(LiveCaptionsServiceSession.read(try XCTUnwrap(FileHandle(forReadingAtPath: "/dev/null")), limit: 1 << 20))
    }
}

final class CaptionRecordedCorpusTests: XCTestCase {
    func testRecordedCallAudioGivesTheRecordedCaptions() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected-call.json"))) as? [String: String] ?? [:]
        XCTAssertFalse(expected.isEmpty)
        let models = try CaptionModels(recognizer: [UInt8](Data(contentsOf: root.appendingPathComponent("en-ru-uk.tzf"))), voiceDetector: [UInt8](Data(contentsOf: root.appendingPathComponent("silero_vad.onnx"))), threads: 4)
        for (key, text) in expected {
            let parts = key.split(separator: ".").map(String.init)
            let (name, suffix) = (parts[0], parts[1])
            let rate = suffix == "48k" ? 48_000 : 44_100
            let pcm = try Data(contentsOf: root.appendingPathComponent("\(name).\(suffix).s16"))
            var resampler = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let session = try XCTUnwrap(CaptionSession(models: models, languages: [String(name.prefix(2))]))
            var pending: [Float] = []
            var events: [CaptionEvent] = []
            var offset = 0
            while offset < pcm.count {
                let end = min(pcm.count, offset + rate / 100 * 2)
                pending += resampler.process(int16: pcm[offset ..< end])
                if pending.count >= 1_600 {
                    events += CaptionEvent.decodeList(session.pushRaw(try XCTUnwrap(LiveCaptionsXPCInterface.decode(LiveCaptionsXPCInterface.encode(pending)))))
                    pending.removeAll()
                }
                offset = end
            }
            events += CaptionEvent.decodeList(session.pushRaw(pending))
            events += CaptionEvent.decodeList(session.finishRaw())
            var committed = ""
            for case let .commit(words) in events {
                CaptionText.append(words, to: &committed)
            }
            XCTAssertEqual(committed, text, key)
        }
    }
}
