import AudioDecodeCore
import AudioDecodeHelperCore
#if canImport(AudioToolbox)
import AudioDecodeServer
#endif
import LoomAudioPayload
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

    private func assertFailure(_ data: Data, _ failure: AudioDecodeFailure, ext: String = "wav", limits: LoomAudioLimits = .plugin, line: UInt = #line) {
        XCTAssertThrowsError(try PortableAudioDecoder.decode(data, fileExtension: ext, limits: limits), line: line) { XCTAssertEqual($0 as? AudioDecodeFailure, failure, line: line) }
    }

    func testKnownWaveformMatchesItsSamplesAndAudioToolbox() throws {
        for (bits, float) in [(8, false), (16, false), (24, false), (32, false), (32, true), (64, true)] {
            for (channels, rate, extensible) in [(1, 8000, false), (2, 44100, false), (2, 48000, true)] {
                let (samples, expected) = waveform(frames: 5001, channels: channels, bits: bits, float: float)
                let data = riff(format(tag: float ? 3 : 1, channels: channels, rate: rate, bits: bits, valid: extensible ? bits : nil), chunk("LIST", Data([1, 2, 3])), chunk("data", samples))
                let payload = try PortableAudioDecoder.decode(data, fileExtension: "WAV")
                XCTAssertEqual(payload, LoomAudioPayload(sampleRate: rate, channels: channels, frames: 5001, samples: expected), "\(bits) \(float) \(channels)")
                #if canImport(AudioToolbox)
                let native = try AudioDecoder.decode(data, fileExtension: "wav")
                XCTAssertEqual([native.sampleRate, native.channels, native.frames], [rate, channels, 5001])
                let difference = zip(native.samples, payload.samples).map { abs($0 - $1) }.max() ?? 1
                XCTAssertLessThanOrEqual(difference, 0x1p-23, "\(bits) \(float) \(channels)")
                #endif
            }
        }
    }

    func testRejectsBadHeadersAndStillDecodesAValidFile() throws {
        let samples = Data((0..<800).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let fmt = format(), data = chunk("data", samples), valid = riff(fmt, data)
        let expected = try PortableAudioDecoder.decode(valid, fileExtension: "wav")
        let malformed: [Data] = [
            riff(fmt, data, size: 0), riff(fmt, data, size: 100), riff(fmt, data, size: valid.count - 7), riff(fmt, data, size: 0xffff_ffff),
            riff(fmt, chunk("data", samples, size: 802)), riff(fmt, chunk("data", samples, size: 0xffff_ffff)), Data(valid.dropLast(400)), Data(valid.prefix(12)),
            riff(fmt, chunk("data", samples.dropLast())), riff(fmt, chunk("data", Data())), riff(format(channels: 2), chunk("data", samples.dropLast(2))),
            riff(fmt), riff(data), riff(data, fmt), riff(fmt, fmt, data), riff(fmt, data, data),
            riff(fmt, chunk("LIST", Data(count: 4), size: 5000), data), riff(fmt, data, Data([1, 2, 3])), riff(chunk("fmt ", fmt.dropFirst(8).prefix(14)), data),
            riff(format(align: 0), data), riff(format(align: 4), data), riff(format(align: 65535), data),
            riff(format(channels: 0, align: 2), data), riff(format(channels: 9), data), riff(format(channels: 65535, align: 2), data),
            riff(format(rate: 0), data), riff(format(rate: 7999), data), riff(format(rate: 192_001), data),
            riff(format(valid: 0), data), riff(format(valid: 17), data), riff(chunk("fmt ", format(valid: 16).dropFirst(8).prefix(18)), data),
        ]
        for (index, file) in malformed.enumerated() {
            XCTAssertThrowsError(try PortableAudioDecoder.decode(file, fileExtension: "wav"), "\(index)") { XCTAssertEqual($0 as? AudioDecodeFailure, .malformed, "\(index)") }
            XCTAssertEqual(try PortableAudioDecoder.decode(valid, fileExtension: "wav"), expected)
        }
        XCTAssertEqual(try PortableAudioDecoder.decode(join(Data([9]), valid, Data([1, 2, 3])).dropFirst(), fileExtension: "wav"), expected)
    }

    func testRejectsUnsupportedFormatsAndLimits() {
        let data = chunk("data", Data(count: 960)), valid = riff(format(), data)
        let unsupported: [Data] = [
            riff(format(tag: 7, bits: 8), data), riff(format(tag: 2, bits: 4, align: 256), data), riff(format(tag: 7, bits: 8, valid: 8), data),
            riff(format(bits: 0), data), riff(format(bits: 12, align: 2), data), riff(format(bits: 64), data), riff(format(tag: 3), data), riff(format(bits: 65535, align: 2), data),
            riff(format(channels: 3), data), riff(format(rate: 96000), data),
        ]
        for file in unsupported { assertFailure(file, .unsupported) }
        assertFailure(valid, .unsupported, ext: "mp3")
        assertFailure(valid, .unsupported, ext: "caf")
        assertFailure(join(Data("RIFX".utf8), valid.dropFirst(4)), .unsupported)
        assertFailure(join(Data("caff".utf8), Data([0, 1]), Data(count: 64)), .unsupported, ext: "caf")
        assertFailure(join(Data([0, 0, 0, 0x18]), Data("ftypM4A ".utf8), Data(count: 64)), .unsupported, ext: "m4a")
        assertFailure(join(Data([0xff, 0xf1, 0x50, 0x80]), Data(count: 64)), .unsupported, ext: "aac")
        assertFailure(Data(), .tooLarge)
        assertFailure(Data(count: LoomAudioLimits.plugin.maxFileBytes + 1), .tooLarge)
        assertFailure(riff(format(), chunk("data", Data(count: 8000 * 2 * 60 + 2))), .tooLong)
        assertFailure(valid, .tooLong, limits: LoomAudioLimits(maxFileBytes: 2 << 20, maxSeconds: 60, maxPayloadBytes: 1000))
    }

    func testPayloadChecksSamplesAndFrameCount() throws {
        let floats: [Float] = [.nan, .infinity, -9, 9, 0.5]
        let data = riff(format(tag: 3, bits: 32), chunk("data", floats.reduce(into: Data()) { $0.append(little(UInt64($1.bitPattern), 4)) }))
        let payload = try PortableAudioDecoder.decode(data, fileExtension: "wav")
        XCTAssertEqual(payload.samples, [0, 0, -4, 4, 0.5])
        var encoded = payload.encoded()
        XCTAssertEqual(try LoomAudioPayload.decode(encoded, limits: .plugin), payload)
        for (frames, failure) in [(UInt8(4), LoomAudioPayloadError.trailingBytes), (6, .truncated), (0, .badFormat)] {
            encoded[12] = frames
            XCTAssertThrowsError(try LoomAudioPayload.decode(encoded, limits: .plugin)) { XCTAssertEqual($0 as? LoomAudioPayloadError, failure) }
        }
        for frames in [0, 1, 3] {
            var planes: [[Float]] = [[0, 0], [0, 0]]
            XCTAssertThrowsError(try AudioDecodePolicy.payload(sampleRate: 8000, frames: frames, planes: &planes, limits: .plugin)) { XCTAssertEqual($0 as? AudioDecodeFailure, .malformed) }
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
                XCTAssertNoThrow(try payload.validate(limits: .plugin))
                #if canImport(AudioToolbox)
                if let native = try? AudioDecoder.decode(data, fileExtension: "wav") {
                    XCTAssertEqual([native.sampleRate, native.channels, native.frames], [payload.sampleRate, payload.channels, payload.frames])
                    XCTAssertLessThanOrEqual(zip(native.samples, payload.samples).map { abs($0 - $1) }.max() ?? 1, 0x1p-23)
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
