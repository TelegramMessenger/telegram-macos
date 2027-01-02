import ContentDigest
import XCTest
@testable import LiveCaptions
@testable import LiveCaptionsCore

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

private func pseudoRandomBytes(count: Int, seed: UInt32) -> [UInt8] {
    var state = seed
    return (0 ..< count).map { _ in
        state = state &* 1_664_525 &+ 1_013_904_223
        return UInt8(truncatingIfNeeded: state >> 24)
    }
}

private func fingerprint(_ floats: [Float]) -> String {
    return "\(floats.count) \(SHA256Digest.hexadecimal(SHA256Digest.hash(littleEndianBytes(floats))))"
}

private func bitPatterns(_ floats: [Float]?) -> [UInt32]? {
    return floats?.map(\.bitPattern)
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
            let resampler = try XCTUnwrap(CaptionResampler(inputRate: rate))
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
