import Foundation
import TelegramRust

public enum PlatformPhotoJPEG {
    public enum Layout {
        case bgrx
        case premultipliedRGBA
    }

    public static func fits(width: Int, height: Int) -> Bool {
        var input = [UInt8]()
        input.reserveCapacity(16)
        PlatformJPEG.appendU64(&input, UInt64(bitPattern: Int64(width)))
        PlatformJPEG.appendU64(&input, UInt64(bitPattern: Int64(height)))
        var none: [UInt8] = []
        return telegram_jpeg_photo_fits(0, input, input.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    public static func encode(width: Int, height: Int, quality: Float, layout: Layout, rows: (Range<Int>) -> [UInt8]) -> Data? {
        guard fits(width: width, height: height), quality.isFinite else { return nil }
        var header = [UInt8]()
        header.reserveCapacity(24)
        PlatformJPEG.appendU64(&header, UInt64(bitPattern: Int64(width)))
        PlatformJPEG.appendU64(&header, UInt64(bitPattern: Int64(height)))
        PlatformJPEG.appendU32(&header, quality.bitPattern)
        PlatformJPEG.appendU32(&header, layout == .bgrx ? 0 : 1)
        guard let session = telegram_jpeg_photo_start(0, header, header.count).object else { return nil }
        defer { _ = loom_bridge_free(session) }
        var none: [UInt8] = []
        for top in stride(from: 0, to: height, by: 16) {
            let lines = top ..< min(top + 16, height)
            let bytes = rows(lines)
            guard bytes.count == lines.count * width * 4,
                  telegram_jpeg_photo_add(session, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE else { return nil }
        }
        return telegram_jpeg_photo_finish(session, [], 0).bytes.map { Data($0) }
    }
}
