import AudioDecodeHelperCore
#if canImport(AudioToolbox)
import AudioDecodeServer
#endif
import LoomWireBytes
import XCTest

final class PortableAudioDecoderTests: XCTestCase {
    private func little(_ value: UInt64, _ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) })
    }

    private func join(_ parts: Data...) -> Data { parts.reduce(into: Data()) { $0.append($1) } }

    private func chunk(_ id: String, _ body: Data, size: Int? = nil) -> Data {
        join(Data(id.utf8), little(UInt64(size ?? body.count), 4), body, Data(count: body.count % 2))
    }

    private func format(tag: UInt64 = 1, channels: Int = 1, rate: Int = 8000, bits: Int = 16, align: Int? = nil, valid: Int? = nil) -> Data {
        let align = align ?? channels * bits / 8
        var body = Data()
        for (value, count) in [(valid == nil ? Int(tag) : 0xfffe, 2), (channels, 2), (rate, 4), (rate * align, 4), (align, 2), (bits, 2)] { body.append(little(UInt64(value), count)) }
        if let valid {
            for (value, count) in [(22, 2), (valid, 2), (channels == 1 ? 4 : 3, 4), (Int(tag), 4)] { body.append(little(UInt64(value), count)) }
            body.append(contentsOf: [0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71])
        }
        return chunk("fmt ", body)
    }

    private func riff(_ chunks: Data..., size: Int? = nil) -> Data {
        let body = chunks.reduce(into: Data("WAVE".utf8)) { $0.append($1) }
        return join(Data("RIFF".utf8), little(UInt64(size ?? body.count), 4), body)
    }

    private func waveform(frames: Int, channels: Int, bits: Int, float: Bool) -> (Data, [Float]) {
        var data = Data(), planes = [[Float]](repeating: [], count: channels)
        for frame in 0..<frames {
            for channel in 0..<channels {
                let value = sin(Double(frame * (channel + 1)) * 0.17) * (frame % 7 == 0 ? 1 : 0.6)
                if float {
                    data.append(bits == 32 ? little(UInt64(Float(value).bitPattern), 4) : little(value.bitPattern, 8))
                    planes[channel].append(Float(value))
                } else {
                    let scale = Double(sign: .plus, exponent: bits - 1, significand: 1)
                    let level = Int64(max(-scale, min(scale - 1, (value * scale).rounded())))
                    data.append(little(UInt64(bitPattern: bits == 8 ? level + 128 : level), bits / 8))
                    planes[channel].append(Float(Double(level) / scale))
                }
            }
        }
        return (data, planes.flatMap { $0 })
    }

    private func samples(_ payload: Data) -> [Float] { LoomWireBytes.words32(payload, in: 16..<payload.count).map(Float.init(bitPattern:)) }

    func testKnownWaveformMatchesItsSamplesAndAudioToolbox() throws {
        for (bits, float) in [(8, false), (16, false), (24, false), (32, false), (32, true), (64, true)] {
            for (channels, rate, extensible) in [(1, 8000, false), (2, 44100, false), (2, 48000, true)] {
                let (sound, expected) = waveform(frames: 5001, channels: channels, bits: bits, float: float)
                let data = riff(format(tag: float ? 3 : 1, channels: channels, rate: rate, bits: bits, valid: extensible ? bits : nil), chunk("LIST", Data([1, 2, 3])), chunk("data", sound))
                let payload = try PortableAudioDecoder.decode(data, fileExtension: "WAV")
                XCTAssertEqual(payload.prefix(16), join(Data("TGA1".utf8), little(1, 2), little(UInt64(channels), 2), little(UInt64(rate), 4), little(5001, 4)))
                XCTAssertEqual(samples(payload), expected, "\(bits) \(float) \(channels)")
                #if canImport(AudioToolbox)
                let native = try AudioDecoder.decode(data, fileExtension: "wav")
                XCTAssertEqual(native.prefix(16), payload.prefix(16))
                let difference = zip(samples(native), samples(payload)).map { abs($0 - $1) }.max() ?? 1
                XCTAssertLessThanOrEqual(difference, 0x1p-23, "\(bits) \(float) \(channels)")
                #endif
            }
        }
    }

    func testMutatedFilesAreRejectedOrMatchAudioToolbox() {
        let seeds = [(1, 16, false, false), (2, 24, false, true), (2, 32, true, false)].map { channels, bits, float, extensible in
            riff(format(tag: float ? 3 : 1, channels: channels, bits: bits, valid: extensible ? bits : nil), chunk("LIST", Data([1, 2, 3])), chunk("data", waveform(frames: 40, channels: channels, bits: bits, float: float).0))
        }
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15, accepted = 0, rejected = 0
        func next(_ bound: Int) -> Int { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return Int(state % UInt64(bound)) }
        let extremes: [UInt8] = [0, 1, 2, 0x7f, 0x80, 0xff]
        for i in 0..<6000 {
            var data = seeds[i % seeds.count]
            for _ in 0...next(3) {
                let offset = next(3) == 0 ? next(data.count) : 4 + next(80)
                data[offset] = next(2) == 0 ? extremes[next(extremes.count)] : UInt8(next(256))
            }
            if next(4) == 0 { data = data.prefix(12 + next(data.count - 12)) }
            do {
                let payload = try PortableAudioDecoder.decode(data, fileExtension: "wav")
                XCTAssertLessThanOrEqual(samples(payload).map(abs).max() ?? 5, 4)
                #if canImport(AudioToolbox)
                if let native = try? AudioDecoder.decode(data, fileExtension: "wav") {
                    XCTAssertEqual(native.prefix(16), payload.prefix(16))
                    XCTAssertLessThanOrEqual(zip(samples(native), samples(payload)).map { abs($0 - $1) }.max() ?? 1, 0x1p-23)
                }
                #endif
                accepted += 1
            } catch {
                XCTAssertNotNil(error as? AudioDecodeFailure)
                rejected += 1
            }
        }
        XCTAssertGreaterThan(accepted, 0)
        XCTAssertGreaterThan(rejected, 0)
    }
}
