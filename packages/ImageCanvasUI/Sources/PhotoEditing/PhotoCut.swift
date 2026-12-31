import Foundation
import TelegramRust

public struct PhotoCut: Sendable {
    public enum Turn: String, Sendable { case right, down, left }

    public let columns: Int
    public let rows: Int
    public let fullSize: CGSize
    public let transform: AffineTransform
    public let frame: CGRect

    public init?(width: Int, height: Int, turn: Turn? = nil, isMirrored: Bool = false, crop: CGRect? = nil) {
        let part = crop ?? NSZeroRect
        let side = switch turn { case nil: TelegramPhotoTurnNone; case .right?: TelegramPhotoTurnRight; case .down?: TelegramPhotoTurnDown; case .left?: TelegramPhotoTurnLeft }
        var ask = TelegramPhotoCutAsk(width: Int64(width), height: Int64(height), turn: side, is_mirrored: isMirrored ? 1 : 0, has_crop: crop == nil ? 0 : 1,
            x: part.origin.x, y: part.origin.y, crop_width: part.size.width, crop_height: part.size.height)
        var cut = TelegramPhotoCut()
        guard telegram_photo_cut(0, &ask, MemoryLayout<TelegramPhotoCutAsk>.size, &cut, MemoryLayout<TelegramPhotoCut>.size) == TELEGRAM_RUST_DONE else { return nil }
        (columns, rows) = (Int(cut.columns), Int(cut.rows))
        fullSize = NSMakeSize(cut.full_width, cut.full_height)
        transform = AffineTransform(m11: cut.m11, m12: cut.m12, m21: cut.m21, m22: cut.m22, tX: cut.tx, tY: cut.ty)
        frame = NSMakeRect(cut.x, cut.y, cut.width, cut.height)
    }

    public static func crop(_ selection: CGRect, from selectedSize: CGSize, to size: CGSize) -> CGRect? {
        let input: [Double] = [selection.origin.x, selection.origin.y, selection.size.width, selection.size.height,
                               selectedSize.width, selectedSize.height, size.width, size.height]
        var part = [0.0, 0.0, 0.0, 0.0]
        guard telegram_photo_cut_crop(0, input, 64, &part, 32) == TELEGRAM_RUST_DONE else { return nil }
        return NSMakeRect(part[0], part[1], part[2], part[3])
    }
}
