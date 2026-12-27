import DocumentRecords
import Foundation
import TelegramRust

public struct IconPNG {
    public let width, height: Int
    private let bytes: [UInt8]

    public init?(_ bytes: [UInt8], pixelLimit: Int, frame: CGSize? = nil) {
        var size = [UInt8](repeating: 0, count: 4)
        guard pixelLimit > 0, telegram_png_dimensions(UInt64(pixelLimit), bytes, bytes.count, &size, 4) == TELEGRAM_RUST_DONE else { return nil }
        width = Int(size[0]) | Int(size[1]) << 8
        height = Int(size[2]) | Int(size[3]) << 8
        if let frame, frame.width != CGFloat(width) || frame.height != CGFloat(height) { return nil }
        self.bytes = bytes
    }

    public func preview(_ size: CGSize?) -> DocumentImagePreview? {
        let frame = UInt64(width) | UInt64(height) << 16
        guard let pixels = telegram_png_pixels(frame, bytes, bytes.count).bytes, pixels.count == width * height * 4 else { return nil }
        return DocumentImagePreview(data: Data(pixels), width: width, height: height, size: size ?? CGSize(width: CGFloat(width), height: CGFloat(height)))
    }
}
