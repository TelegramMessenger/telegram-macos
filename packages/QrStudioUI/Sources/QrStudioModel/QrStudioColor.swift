import Foundation

package struct QrStudioColor: Equatable {
    package var r, g, b: CGFloat

    package init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        self.r = r; self.g = g; self.b = b
    }

    package init(rgb: UInt32) {
        self.init(CGFloat((rgb >> 16) & 0xff) / 255, CGFloat((rgb >> 8) & 0xff) / 255, CGFloat(rgb & 0xff) / 255)
    }

    package static func mix(_ x: QrStudioColor, _ y: QrStudioColor, _ t: CGFloat) -> QrStudioColor {
        QrStudioColor(x.r + (y.r - x.r) * t, x.g + (y.g - x.g) * t, x.b + (y.b - x.b) * t)
    }

    package var rgb: UInt32 {
        func channel(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return (channel(r) << 16) | (channel(g) << 8) | channel(b)
    }

    package var hex: String { String(format: "#%06x", self.rgb) }
}

package enum QrStudioPaletteId: Hashable {
    case color(Int32)
    case backdrop(Int32)

    package init?(key: String) {
        guard let value = Int32(key.dropFirst(2)) else { return nil }
        switch key.prefix(2) {
        case "b:": self = .backdrop(value)
        case "c:": self = .color(value)
        default: return nil
        }
    }
}
