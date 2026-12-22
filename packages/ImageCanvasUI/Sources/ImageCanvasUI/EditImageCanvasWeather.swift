#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomCore
import Colors

public struct EditImageCanvasWeather: Codable, Equatable, EditImageCanvasBadgeAppearance {
    public let emoji: String
    public let temperature: Double
    var style: EditImageCanvasBadgeStyle = .white
    var customColor: EditImageCanvasColor?
    var artwork: EditImageCanvasEntity.Sticker?

    var mediaColor: Int32 {
        let value: UInt32
        switch style {
        case .white: value = 0xffffffff
        case .black: value = 0xff000000
        case .transparent: value = 0x51000000
        case .custom: value = color.nsColor.argb
        }
        return Int32(bitPattern: value)
    }

    func layout(referenceSize: CGSize) -> EditImageCanvasBadgePlan {
        EditImageCanvasBadgePlan.measure("weather", [.string(LoomLocaleFormatters.temperature(temperature).localizedUppercase), .string(emoji), .string(emoji + "\u{FE0F}")], referenceSize: referenceSize)
    }
}
