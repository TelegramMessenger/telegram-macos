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
        return Self.word(out, 0)
    }

    public func preview(fitting size: CGSize?, pixelLimit: Int, frameIndex: Int? = nil) -> DocumentImagePreview? {
        guard pixelLimit > 0 else { return nil }
        var flags = UInt64(min(pixelLimit, Int(Int64.max >> 2)))
        var request: [UInt8] = []
        if let frameIndex {
            guard frameIndex >= 0, frameIndex <= Int(UInt32.max) else { return nil }
            flags |= UInt64(1) << 63
            request.reserveCapacity(4 + data.count)
            Self.append(UInt32(frameIndex), to: &request)
        } else if let size {
            flags |= UInt64(1) << 62
            request.reserveCapacity(16 + data.count)
            Self.append(Double(size.width).bitPattern, to: &request)
            Self.append(Double(size.height).bitPattern, to: &request)
        }
        request.append(contentsOf: data)
        guard var raw = telegram_ico_preview(flags, request, request.count).bytes, raw.count >= 8 else { return nil }
        let at = raw.count - 8
        let width = Self.word(raw, at), height = Self.word(raw, at + 4)
        raw.removeLast(8)
        guard width > 0, height > 0, width <= pixelLimit / height, width <= raw.count / 4 / height, raw.count == width * height * 4 else { return nil }
        return DocumentImagePreview(data: Data(raw), width: width, height: height, size: size ?? CGSize(width: CGFloat(width), height: CGFloat(height)))
    }

    private static func word(_ bytes: [UInt8], _ at: Int) -> Int {
        Int(UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)
    }

    private static func append(_ value: UInt32, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: 32, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func append(_ value: UInt64, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
}
