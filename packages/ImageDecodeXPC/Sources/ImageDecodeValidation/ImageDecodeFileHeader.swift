import Foundation
import TelegramRust

public struct ImageDecodeFileHeader: Equatable {
    public enum Kind: String {
        case jpeg = "public.jpeg"
        case png = "public.png"
        case gif = "com.compuserve.gif"
        case webP = "org.webmproject.webp"
    }

    public let kind: Kind
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var orientation = 1
    public private(set) var hasAlpha = false
    public private(set) var isAnimated = false
    public private(set) var frameDurations: [Double] = []
    public private(set) var largestFrameBytes = 0
    public private(set) var end = Int.max
    private var exifBlocks: [Int] = [], profileBlocks: [Int] = []

    public init?(_ data: Data) {
        let input = Array(data)
        guard let raw = telegram_images_file_header(0, input, input.count).bytes, raw.count >= 72 else { return nil }
        let flags = ImageDecodeBytes.u64(raw, 0)
        switch flags & 3 {
        case 0: kind = .jpeg
        case 1: kind = .png
        case 2: kind = .gif
        case 3: kind = .webP
        default: return nil
        }
        width = ImageDecodeBytes.i64(raw, 8)
        height = ImageDecodeBytes.i64(raw, 16)
        orientation = ImageDecodeBytes.i64(raw, 24)
        largestFrameBytes = ImageDecodeBytes.i64(raw, 32)
        let rawEnd = ImageDecodeBytes.u64(raw, 40)
        let durationsCount = Int(ImageDecodeBytes.u64(raw, 48))
        let exifCount = Int(ImageDecodeBytes.u64(raw, 56))
        let profileCount = Int(ImageDecodeBytes.u64(raw, 64))
        guard durationsCount >= 0, exifCount >= 0, profileCount >= 0,
              raw.count == 72 + (durationsCount + exifCount + profileCount) * 8 else { return nil }
        hasAlpha = flags & (1 << 8) != 0
        isAnimated = flags & (1 << 9) != 0
        end = flags & (1 << 10) != 0 ? Int(rawEnd) : Int.max
        var offset = 72
        frameDurations.reserveCapacity(durationsCount)
        for _ in 0 ..< durationsCount {
            frameDurations.append(Double(bitPattern: ImageDecodeBytes.u64(raw, offset)))
            offset += 8
        }
        exifBlocks.reserveCapacity(exifCount)
        for _ in 0 ..< exifCount {
            exifBlocks.append(Int(ImageDecodeBytes.u64(raw, offset)))
            offset += 8
        }
        profileBlocks.reserveCapacity(profileCount)
        for _ in 0 ..< profileCount {
            profileBlocks.append(Int(ImageDecodeBytes.u64(raw, offset)))
            offset += 8
        }
    }

    public func hideBlocks(in bytes: inout [UInt8], exceptFirstEXIF: Bool) {
        for offset in exifBlocks.dropFirst(exceptFirstEXIF ? 1 : 0) + profileBlocks where offset >= 0 && offset < bytes.count { bytes[offset] = 0 }
        bytes.removeLast(max(0, bytes.count - end))
    }
}
