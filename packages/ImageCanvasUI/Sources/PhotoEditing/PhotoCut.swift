import Foundation
import TelegramRust

public struct PhotoCut: Equatable, Sendable {
    public enum Turn: String, Sendable { case right, down, left }

    private final class Handle: Sendable {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { _ = loom_bridge_free(id) }
    }

    public let columns: Int
    public let rows: Int
    public let fullSize: CGSize
    public let transform: AffineTransform
    public let frame: CGRect
    private let sourceBytes: Int
    private let handle: Handle

    private static func turnCode(_ turn: Turn?) -> UInt64 {
        switch turn { case nil: 0; case .right?: 1; case .down?: 2; case .left?: 3 }
    }

    public init?(width: Int, height: Int, turn: Turn? = nil, isMirrored: Bool = false, crop: CGRect? = nil) {
        let flags = Self.turnCode(turn) | (isMirrored ? (1 << 8) : 0) | (crop != nil ? (1 << 9) : 0)
        let input: [UInt64] = [
            UInt64(bitPattern: Int64(width)), UInt64(bitPattern: Int64(height)), flags,
            Double(crop?.origin.x ?? 0).bitPattern, Double(crop?.origin.y ?? 0).bitPattern,
            Double(crop?.size.width ?? 0).bitPattern, Double(crop?.size.height ?? 0).bitPattern,
        ]
        guard let id = telegram_photo_cut_open(0, input, input.count * 8).object else { return nil }
        let handle = Handle(id)
        var out = [UInt64](repeating: 0, count: 14)
        let none: [UInt8] = []
        guard telegram_photo_cut_info(id, none, 0, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        (columns, rows, sourceBytes, self.handle) = (Int(out[0]), Int(out[1]), width * height * 4, handle)
        fullSize = NSMakeSize(Double(bitPattern: out[2]), Double(bitPattern: out[3]))
        transform = AffineTransform(m11: Double(bitPattern: out[4]), m12: Double(bitPattern: out[5]),
                                    m21: Double(bitPattern: out[6]), m22: Double(bitPattern: out[7]),
                                    tX: Double(bitPattern: out[8]), tY: Double(bitPattern: out[9]))
        frame = NSMakeRect(Double(bitPattern: out[10]), Double(bitPattern: out[11]),
                           Double(bitPattern: out[12]), Double(bitPattern: out[13]))
    }

    public static func == (lhs: PhotoCut, rhs: PhotoCut) -> Bool {
        var none: [UInt8] = []
        let other: [UInt64] = [rhs.handle.id]
        return telegram_photo_cut_equal(lhs.handle.id, other, 8, &none, 0) == TELEGRAM_RUST_DONE
    }

    public func pixels(_ source: [UInt8]) -> [UInt8]? {
        guard source.count == sourceBytes else { return nil }
        var out = [UInt8](repeating: 0, count: columns * rows * 4)
        return telegram_photo_cut_pixels(handle.id, source, source.count, &out, out.count) == TELEGRAM_RUST_DONE ? out : nil
    }

    public static func size(_ size: CGSize, turned turn: Turn?) -> CGSize {
        let input: [UInt64] = [Double(size.width).bitPattern, Double(size.height).bitPattern, turnCode(turn)]
        var out: [UInt64] = [0, 0]
        _ = telegram_photo_cut_size(0, input, 24, &out, 16)
        return NSMakeSize(Double(bitPattern: out[0]), Double(bitPattern: out[1]))
    }

    public static func crop(_ selection: CGRect, from selectedSize: CGSize, to size: CGSize) -> CGRect? {
        let input: [UInt64] = [
            Double(selection.origin.x).bitPattern, Double(selection.origin.y).bitPattern,
            Double(selection.size.width).bitPattern, Double(selection.size.height).bitPattern,
            Double(selectedSize.width).bitPattern, Double(selectedSize.height).bitPattern,
            Double(size.width).bitPattern, Double(size.height).bitPattern,
        ]
        var out: [UInt64] = [0, 0, 0, 0]
        guard telegram_photo_cut_crop(0, input, 64, &out, 32) == TELEGRAM_RUST_DONE else { return nil }
        return NSMakeRect(Double(bitPattern: out[0]), Double(bitPattern: out[1]),
                          Double(bitPattern: out[2]), Double(bitPattern: out[3]))
    }
}
