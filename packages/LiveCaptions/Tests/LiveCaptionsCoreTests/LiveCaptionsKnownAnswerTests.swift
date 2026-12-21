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

private func pseudoRandomBytes(count: Int, seed: UInt32) -> [UInt8] {
    var state = seed
    var bytes = [UInt8](repeating: 0, count: count)
    for index in 0 ..< count {
        state = state &* 1_664_525 &+ 1_013_904_223
        bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
    }
    return bytes
}

private func speechLikeInt16(count: Int, rate: Int) -> Data {
    let noise = pseudoRandomBytes(count: count, seed: 7)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(count * 2)
    for index in 0 ..< count {
        let time = Double(index) / Double(rate)
        let voice = 0.45 * sin(2 * Double.pi * 210 * time) + 0.2 * sin(2 * Double.pi * 1_330 * time) + 0.1 * sin(2 * Double.pi * 9_100 * time)
        let value = Int16(max(-32_768, min(32_767, (voice * 32_768).rounded() + Double(Int8(bitPattern: noise[index])) * 16)))
        let bits = UInt16(bitPattern: value)
        bytes.append(UInt8(truncatingIfNeeded: bits))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 8))
    }
    return Data(bytes)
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

    func testResamplingKeepsTheBaseOutputAtEveryRate() {
        var results: [String] = []
        for rate in [8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000, 192_000] {
            let input = speechLikeInt16(count: rate / 5 + 37, rate: rate)
            for chunkBytes in [rate / 100 * 2, 6, 2_002] {
                var resampler = CaptionResampler(inputRate: rate)!
                var output: [Float] = []
                var offset = 0
                while offset < input.count {
                    let end = min(input.count, offset + chunkBytes)
                    output.append(contentsOf: resampler.process(int16: input[offset ..< end]))
                    offset = end
                }
                results.append("\(rate)/\(chunkBytes) \(fingerprint(output))")
            }
        }
        XCTAssertEqual(results, [
            "8000/160 3272 8b61883f3d5246645b46700f6d49d5feea65a7d1852802e6c2171a7bde11c81a",
            "8000/6 3272 8b61883f3d5246645b46700f6d49d5feea65a7d1852802e6c2171a7bde11c81a",
            "8000/2002 3272 8b61883f3d5246645b46700f6d49d5feea65a7d1852802e6c2171a7bde11c81a",
            "16000/320 3237 c5eb27c31c895d7fb9b19b4be354b18196826235f20e8988e1c3862bf04dc214",
            "16000/6 3237 c5eb27c31c895d7fb9b19b4be354b18196826235f20e8988e1c3862bf04dc214",
            "16000/2002 3237 c5eb27c31c895d7fb9b19b4be354b18196826235f20e8988e1c3862bf04dc214",
            "22050/440 3203 7ab0fc9c23eaad907a233c23feeb259390842af1659292ed42c95920f13101ed",
            "22050/6 3203 7ab0fc9c23eaad907a233c23feeb259390842af1659292ed42c95920f13101ed",
            "22050/2002 3203 7ab0fc9c23eaad907a233c23feeb259390842af1659292ed42c95920f13101ed",
            "24000/480 3203 9b9433b9f76d373fab5a5a6153d32f9a27c5095b2298587923d175144df635f1",
            "24000/6 3203 9b9433b9f76d373fab5a5a6153d32f9a27c5095b2298587923d175144df635f1",
            "24000/2002 3203 9b9433b9f76d373fab5a5a6153d32f9a27c5095b2298587923d175144df635f1",
            "32000/640 3203 c69ccf20e2351dfad59a5f2c84baae68d0eb93011d86ec98def21446625a21d9",
            "32000/6 3203 c644a73e5a55eea2b521bdade86efd4cb2c527e543c8a948a21dfe60093fd826",
            "32000/2002 3203 579ea38e9b38613d2875956125a99722d855d85eaed117f94319ac79379c7d2f",
            "44100/882 3196 925e2a5f4dc41b42d56b8e26af5f23209b5cb67fec573fcbe015568843773375",
            "44100/6 3196 925e2a5f4dc41b42d56b8e26af5f23209b5cb67fec573fcbe015568843773375",
            "44100/2002 3196 925e2a5f4dc41b42d56b8e26af5f23209b5cb67fec573fcbe015568843773375",
            "48000/960 3197 9cc857ec2d7c31845d62ee7d698efd3074746cdcd8b52f835713456e2526bc27",
            "48000/6 3197 eb9a2a84e2c091a0cc812b2567b830d4e55b81e940217615d3847790bccc80fd",
            "48000/2002 3197 75abc638111050dcc84b521b5b69b8900d5f877f5c9d251ec0cfc84d5af43c62",
            "96000/1920 3191 deb8ef01c5e54265ddcb45790a81dc5fb54b691008d624aea2032687339a2ef0",
            "96000/6 3191 a89b624c73a181348353b346e6bffc6264cbae20dd66ad5aba288522a93314b1",
            "96000/2002 3191 e7dd9d04fb4d8957ffc3e66786974bcecaa73831bc6eb190860975a93aab4a73",
            "192000/3840 3188 b0a1d6f0c8327c57a29d3e6ec3eaac9823931bcd5a18139954f51a9c8e6f7c1d",
            "192000/6 3188 80d2bd6320bd80683739e0e2f6c70241d1066d5d6a32e99275137331e561bc35",
            "192000/2002 3188 d0f7e08d66d8f314f68382cfb47fc01747490b2edaac289cb2812283fefa2126",
        ])
    }

    func testTheWindowedDotProductMatchesTheSliceOne() {
        let signal = (0 ..< 4_000).map { Float(sin(Double($0) * 0.37) * 0.8 + cos(Double($0) * 0.011) * 0.15) }
        for taps in [1, 17, 49, 113] {
            let filter = CaptionResampler.lowPass(cutoff: 0.2, taps: taps)
            var window: [Float] = []
            for start in stride(from: 0, through: signal.count - taps, by: 7) {
                XCTAssertEqual(CaptionResampler.dot(signal, from: start, filter, window: &window).bitPattern, CaptionResampler.dotThroughWindow(signal, from: start, filter, window: &window).bitPattern, "\(taps) \(start)")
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
