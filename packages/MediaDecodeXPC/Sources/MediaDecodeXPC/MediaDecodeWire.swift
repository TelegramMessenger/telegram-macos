import Foundation
import MediaDecodeValidation

public enum MediaDecodeWire {
    public static func word(_ value: Double) -> Int64 { Int64(bitPattern: value.bitPattern) }
    static func double(_ word: Int64) -> Double { Double(bitPattern: UInt64(bitPattern: word)) }

    public static func encode(_ values: [Int64]) -> Data {
        var bytes = [UInt8](repeating: 0, count: values.count * 8)
        for (index, value) in values.enumerated() { writeLittleEndian(value, to: &bytes, at: index * 8) }
        return Data(bytes)
    }

    public static func decode(_ data: Data, count: Int) -> [Int64]? {
        guard (1 ... 16).contains(count), data.count == count * 8 else { return nil }
        return (0 ..< count).map { readLittleEndianInt64(data, at: data.startIndex + $0 * 8) }
    }

    static func writeLittleEndian(_ value: Int64, to buffer: inout [UInt8], at offset: Int) {
        let bits = UInt64(bitPattern: value)
        for index in 0 ..< 8 { buffer[offset + index] = UInt8(truncatingIfNeeded: bits >> (index * 8)) }
    }

    static func readLittleEndianInt64<Bytes: RandomAccessCollection>(_ buffer: Bytes, at offset: Int) -> Int64
        where Bytes.Element == UInt8, Bytes.Index == Int {
        Int64(bitPattern: (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(buffer[offset + $1]) << ($1 * 8) })
    }
}

public struct MediaDecodeInfo {
    public let width: Int
    public let height: Int
    public let sampleRate: Int
    public let channels: Int
    public let durationValue: Int64
    public let durationTimescale: Int32
    public let rotationRadians: Double
    public let sampleAspectRatio: Double
    public let displayMatrix: (a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double)?
    public let frameRate: Double
    public var turn: AffineTransform {
        displayMatrix.map { AffineTransform(m11: $0.a, m12: $0.b, m21: $0.c, m22: $0.d, tX: $0.tx, tY: $0.ty) } ?? AffineTransform(rotationByRadians: rotationRadians)
    }

    public init?(wire: Data) {
        guard wire.count == 64 || wire.count == 120 || wire.count == 128,
              let values = MediaDecodeWire.decode(wire, count: wire.count / 8) else { return nil }
        self.init(values: values)
    }

    public init?(values: [Int64]) {
        guard values.count == 8 || values.count == 15 || values.count == 16,
              values[4] >= 0, MediaDecodeLimits.acceptsTime(value: values[4], timescale: values[5]) else { return nil }
        let video = values[0] > 0 && values[1] > 0 && values[0] <= MediaDecodeLimits.maximumSide && values[1] <= MediaDecodeLimits.maximumSide && values[0] <= Int64(MediaDecodeLimits.maximumPixels) / values[1] && values[2] == 0 && values[3] == 0
        let audio = values[0] == 0 && values[1] == 0 && (8000 ... 192000).contains(values[2]) && (1 ... 2).contains(values[3])
        let rotation = MediaDecodeWire.double(values[6]), aspect = MediaDecodeWire.double(values[7])
        guard (video || audio), rotation.isFinite, aspect.isFinite, aspect > 0, aspect <= 100 else { return nil }
        let rate = video && values.count == 16 ? MediaDecodeWire.double(values[15]) : 0
        guard rate.isFinite, (0 ... 1000).contains(rate) else { return nil }
        frameRate = rate
        width = Int(values[0]); height = Int(values[1]); sampleRate = Int(values[2]); channels = Int(values[3])
        durationValue = values[4]
        durationTimescale = Int32(values[5])
        rotationRadians = rotation; sampleAspectRatio = aspect
        if values.count >= 15 && values[14] == 1 {
            let transform = values[8 ..< 14].map(MediaDecodeWire.double)
            guard transform.allSatisfy({ $0.isFinite && abs($0) <= 32768 }), abs(transform[0] * transform[3] - transform[1] * transform[2]) > 0.000000000001 else { return nil }
            displayMatrix = (transform[0], transform[1], transform[2], transform[3], transform[4], transform[5])
        } else {
            guard values.count == 8 || values[8 ... 14].allSatisfy({ $0 == 0 }) else { return nil }
            displayMatrix = nil
        }
    }
}
