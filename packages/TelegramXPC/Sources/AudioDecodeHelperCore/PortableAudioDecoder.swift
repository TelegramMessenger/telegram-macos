import Foundation
import LoomAudioPayload

public enum PortableAudioDecoder {
    private struct Format {
        let isFloat: Bool
        let channels: Int
        let sampleRate: Int
        let sampleBytes: Int
    }

    private static let extensibleSuffix: [UInt8] = [0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]

    public static func decode(_ data: Data, fileExtension: String, limits: LoomAudioLimits = .plugin) throws -> LoomAudioPayload {
        let container = try AudioDecodePolicy.container(data, fileExtension: fileExtension, limits: limits)
        guard container == .wav else { return try decodeCompressed(data, container, limits: limits) }
        let bytes = [UInt8](data)
        let (format, samples) = try chunks(bytes)
        guard format.sampleRate <= limits.maxSampleRate, format.channels <= limits.maxChannels else { throw AudioDecodeFailure.unsupported }
        let frameBytes = format.channels * format.sampleBytes
        guard samples.count % frameBytes == 0 else { throw AudioDecodeFailure.malformed }
        let frames = samples.count / frameBytes
        guard frames <= AudioDecodePolicy.maxFrames(sampleRate: format.sampleRate, channels: format.channels, limits: limits) else { throw AudioDecodeFailure.tooLong }
        var planes = (0..<format.channels).map { channel in
            stride(from: samples.lowerBound + channel * format.sampleBytes, to: samples.upperBound, by: frameBytes).map { sample(bytes, at: $0, format) }
        }
        return try AudioDecodePolicy.payload(sampleRate: format.sampleRate, frames: frames, planes: &planes, limits: limits)
    }

    private static func chunks(_ bytes: [UInt8]) throws -> (Format, Range<Int>) {
        let size = Int(word(bytes, at: 4, count: 4))
        guard size >= 4, size <= bytes.count - 8 else { throw AudioDecodeFailure.malformed }
        let end = 8 + size
        var offset = 12
        var format: Format?
        var samples: Range<Int>?
        while offset < end {
            guard end - offset >= 8 else { throw AudioDecodeFailure.malformed }
            let id = bytes[offset..<offset + 4]
            let count = Int(word(bytes, at: offset + 4, count: 4))
            let start = offset + 8
            guard count <= end - start else { throw AudioDecodeFailure.malformed }
            let body = start..<start + count
            if id.elementsEqual("fmt ".utf8) {
                guard format == nil else { throw AudioDecodeFailure.malformed }
                format = try self.format(bytes, body)
            } else if id.elementsEqual("data".utf8) {
                guard format != nil, samples == nil else { throw AudioDecodeFailure.malformed }
                samples = body
            }
            offset = min(end, body.upperBound + count % 2)
        }
        guard let format, let samples else { throw AudioDecodeFailure.malformed }
        return (format, samples)
    }

    private static func format(_ bytes: [UInt8], _ body: Range<Int>) throws -> Format {
        guard body.count >= 16 else { throw AudioDecodeFailure.malformed }
        func field(_ offset: Int, _ count: Int) -> UInt32 { UInt32(truncatingIfNeeded: word(bytes, at: body.lowerBound + offset, count: count)) }
        var tag = field(0, 2)
        let channels = field(2, 2), rate = field(4, 4), bits = field(14, 2)
        if tag == 0xfffe {
            guard body.count >= 40, field(16, 2) >= 22, (1...max(1, bits)).contains(field(18, 2)) else { throw AudioDecodeFailure.malformed }
            guard bytes[body.lowerBound + 26..<body.lowerBound + 40].elementsEqual(extensibleSuffix) else { throw AudioDecodeFailure.unsupported }
            tag = field(24, 2)
        }
        guard tag == 1 || tag == 3 else { throw AudioDecodeFailure.unsupported }
        try AudioDecodePolicy.checkInput(sampleRate: Double(rate), channels: channels)
        try AudioDecodePolicy.checkPCM(bits: bits)
        guard tag == 3 ? bits >= 32 : bits <= 32 else { throw AudioDecodeFailure.unsupported }
        let sampleBytes = Int(bits / 8)
        guard Int(field(12, 2)) == Int(channels) * sampleBytes else { throw AudioDecodeFailure.malformed }
        return Format(isFloat: tag == 3, channels: Int(channels), sampleRate: Int(rate), sampleBytes: sampleBytes)
    }

    private static func sample(_ bytes: [UInt8], at offset: Int, _ format: Format) -> Float {
        let raw = word(bytes, at: offset, count: format.sampleBytes)
        if format.isFloat {
            return format.sampleBytes == 4 ? Float(bitPattern: UInt32(truncatingIfNeeded: raw)) : Float(Double(bitPattern: raw))
        }
        let signed = format.sampleBytes == 1 ? raw ^ 0x80 : raw
        return Float(Int32(truncatingIfNeeded: signed << UInt64(32 - format.sampleBytes * 8))) / 0x1p31
    }

    private static func word(_ bytes: [UInt8], at offset: Int, count: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<count { value |= UInt64(bytes[offset + i]) << UInt64(i * 8) }
        return value
    }
}
