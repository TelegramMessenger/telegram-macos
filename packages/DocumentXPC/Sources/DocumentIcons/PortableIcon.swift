import DocumentRecords
import Foundation
import TelegramRust

public struct PortableIcon {
    public static let png: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    public static let icoSignature: [UInt8] = [0, 0, 1, 0]
    private let data: Data

    public init?(_ data: Data) {
        guard data.starts(with: Self.png) || data.starts(with: Self.icoSignature) else { return nil }
        self.data = data
    }

    public var count: Int {
        guard data.starts(with: Self.icoSignature) else { return 1 }
        var out = [UInt8](repeating: 0, count: 4)
        let input = Array(data)
        guard telegram_ico_frame_count(0, input, input.count, &out, 4) == TELEGRAM_RUST_DONE else { return 0 }
        var reader = TelegramRustReader(out)
        return reader.count() ?? 0
    }

    public func preview(pixelLimit: Int, frameIndex: Int? = nil) -> DocumentImagePreview? {
        guard pixelLimit > 0 else { return nil }
        var flags = UInt64(min(pixelLimit, Int(Int64.max >> 2)))
        var request: [UInt8] = []
        if let frameIndex {
            guard frameIndex >= 0, frameIndex <= Int(UInt32.max) else { return nil }
            flags |= UInt64(1) << 63
            request.reserveCapacity(4 + data.count)
            request.append(littleEndian: UInt32(frameIndex))
        }
        request.append(contentsOf: data)
        guard let raw = telegram_ico_preview(flags, request, request.count).bytes, raw.count >= 8 else { return nil }
        var reader = TelegramRustReader(raw)
        let pixelBytes = raw.count - 8
        reader.offset = pixelBytes
        guard let width = reader.count(), let height = reader.count() else { return nil }
        guard width > 0, height > 0, width <= pixelLimit / height, width <= pixelBytes / 4 / height, pixelBytes == width * height * 4 else { return nil }
        return DocumentImagePreview(data: Data(raw.prefix(pixelBytes)), width: width, height: height, size: CGSize(width: CGFloat(width), height: CGFloat(height)))
    }
}
