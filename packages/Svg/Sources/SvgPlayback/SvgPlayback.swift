import Foundation
import TelegramRust

public struct SvgPlayback {
    public enum Command: Equatable {
        case fillStyle(UInt8)
        case strokeStyle(opacity: UInt8, miterLimit: Float, width: Float, cap: UInt8, join: UInt8)
        case beginPath, move(Float, Float), line(Float, Float), curve(Float, Float, Float, Float, Float, Float)
        case close, evenOddFill, fill, stroke
    }

    @usableFromInline let bytes: [UInt8]
    public let width: Int
    public let height: Int
    @usableFromInline var position = 8
    @inlinable public var offset: Int { position }
    @inlinable public var isAtEnd: Bool { offset == bytes.count }

    public init?(_ data: Data) {
        guard data.count >= 8 else { return nil }
        bytes = Array(data)
        width = Int(Int32(bitPattern: Self.word(bytes, 0)))
        height = Int(Int32(bitPattern: Self.word(bytes, 4)))
        guard width > 0, height > 0 else { return nil }
    }

    @inlinable @inline(__always) static func word(_ bytes: [UInt8], _ i: Int) -> UInt32 {
        UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
    }

    public static func validate(_ data: Data, dimensions: (Int, Int) -> Bool) -> Bool {
        let input = Array(data)
        var size = [UInt8](repeating: 0, count: 8)
        guard telegram_svg_playback_validate(0, input, input.count, &size, size.count) == TELEGRAM_RUST_DONE else { return false }
        let width = Int(Int32(bitPattern: Self.word(size, 0)))
        let height = Int(Int32(bitPattern: Self.word(size, 4)))
        return dimensions(width, height)
    }

    @inlinable @inline(__always) public mutating func next() -> Command? { next(limit: .greatestFiniteMagnitude) }

    @inline(__always)
    @inlinable mutating func next(limit: Float) -> Command? {
        guard !isAtEnd else { return nil }
        let operation = bytes[offset], start = offset + 1, remaining = bytes.count - start
        func scalar(_ index: Int) -> Float? {
            let i = start + index
            guard i >= 0, i <= bytes.count - 4 else { return nil }
            let value = Float(bitPattern: Self.word(bytes, i))
            return abs(value) <= limit ? value : nil
        }
        switch operation {
        case 1:
            guard remaining >= 1 else { return nil }
            position = start + 1
            return .fillStyle(bytes[start])
        case 2:
            guard remaining >= 11, bytes[start + 9] <= 2, bytes[start + 10] <= 2,
                  let miter = scalar(1), let width = scalar(5) else { return nil }
            position = start + 11
            return .strokeStyle(opacity: bytes[start], miterLimit: miter, width: width, cap: bytes[start + 9], join: bytes[start + 10])
        case 4, 5:
            guard let x = scalar(0), let y = scalar(4) else { return nil }
            position = start + 8
            return operation == 4 ? .move(x, y) : .line(x, y)
        case 6:
            guard let x1 = scalar(0), let y1 = scalar(4), let x2 = scalar(8),
                  let y2 = scalar(12), let x3 = scalar(16), let y3 = scalar(20) else { return nil }
            position = start + 24
            return .curve(x1, y1, x2, y2, x3, y3)
        case 3: position = start; return .beginPath
        case 7: position = start; return .close
        case 8: position = start; return .evenOddFill
        case 9: position = start; return .fill
        case 10: position = start; return .stroke
        default: return nil
        }
    }
}
