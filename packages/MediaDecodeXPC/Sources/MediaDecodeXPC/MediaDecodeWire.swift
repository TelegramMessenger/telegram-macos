import Foundation
import TelegramRust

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
        var values = [Int64](repeating: 0, count: count)
        guard values.withContiguousMutableStorageIfAvailable({ data.copyBytes(to: $0) }) == data.count else { return nil }
        for i in values.indices { values[i] = Int64(littleEndian: values[i]) }
        return values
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
        var ok: UInt8 = 0
        guard !values.isEmpty, telegram_media_check(8, values, values.count * 8, &ok, 1) == TELEGRAM_RUST_DONE, ok != 0 else { return nil }
        width = Int(values[0]); height = Int(values[1]); sampleRate = Int(values[2]); channels = Int(values[3])
        durationValue = values[4]
        durationTimescale = Int32(values[5])
        rotationRadians = MediaDecodeWire.double(values[6])
        sampleAspectRatio = MediaDecodeWire.double(values[7])
        frameRate = width > 0 && values.count == 16 ? MediaDecodeWire.double(values[15]) : 0
        if values.count >= 15 && values[14] == 1 {
            displayMatrix = (MediaDecodeWire.double(values[8]), MediaDecodeWire.double(values[9]), MediaDecodeWire.double(values[10]),
                             MediaDecodeWire.double(values[11]), MediaDecodeWire.double(values[12]), MediaDecodeWire.double(values[13]))
        } else {
            displayMatrix = nil
        }
    }
}
