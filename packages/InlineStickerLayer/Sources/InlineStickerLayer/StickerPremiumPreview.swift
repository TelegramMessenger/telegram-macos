import Foundation
import LoomCore
import PlatformServices

public enum StickerPremiumPreview {
    public static func dimensionsRecord(_ size: CGSize?) -> Value {
        guard let size else { return .null }
        return .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
    }
}

public func stickerEditBadgeSample(_ image: PlatformImage) -> Value? {
    let side = 16, inset = 5
    guard let bytes = image.pixels(width: 29, height: 29, colorSpace: .sRGB).map({ [UInt8]($0.premultipliedRGBA) }) else { return nil }
    var sums = [0, 0, 0]
    for y in inset ..< inset + side {
        for x in side / 2 ..< side / 2 + side {
            let pixel = (y * 29 + x) * 4
            for channel in 0 ..< 3 { sums[channel] += Int(bytes[pixel + channel]) + 255 - Int(bytes[pixel + 3]) }
        }
    }
    let total = Double(side * side * 255)
    return ["r": .double(Double(sums[0]) / total), "g": .double(Double(sums[1]) / total), "b": .double(Double(sums[2]) / total)]
}
