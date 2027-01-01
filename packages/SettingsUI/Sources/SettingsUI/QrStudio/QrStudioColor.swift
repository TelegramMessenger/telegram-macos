import Foundation
import TelegramRust

struct QrStudioColor: Equatable {
    var r, g, b: CGFloat

    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        self.r = r; self.g = g; self.b = b
    }

    init(rgb: UInt32) {
        self.init(CGFloat((rgb >> 16) & 0xff) / 255, CGFloat((rgb >> 8) & 0xff) / 255, CGFloat(rgb & 0xff) / 255)
    }

    var rgb: UInt32 {
        func channel(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return (channel(r) << 16) | (channel(g) << 8) | channel(b)
    }

    var hex: String { String(format: "#%06x", self.rgb) }

    private static func color(_ rule: UInt64, _ input: [CGFloat]) -> QrStudioColor {
        var out = Array(input.prefix(3))
        let done = telegram_qr_color(rule, input, input.count * 8, &out, 24) == TELEGRAM_RUST_DONE
        assert(done, "qr-writer gave no color")
        return QrStudioColor(out[0], out[1], out[2])
    }

    var ink: QrStudioColor { Self.color(0, [r, g, b]) }

    static func mixLab(_ x: QrStudioColor, _ y: QrStudioColor, _ t: CGFloat) -> QrStudioColor {
        color(2, [x.r, x.g, x.b, y.r, y.g, y.b, t])
    }

    static func ink(center: QrStudioColor, edge: QrStudioColor) -> QrStudioColor {
        mixLab(center, edge, 0.72).ink
    }
}

struct QrStudioPalette: Equatable {
    let id: Int32
    let name: String
    let colors: [QrStudioColor]
    let ink: QrStudioColor

    private init(id: Int32, name: String, rgb: [UInt32], ink: QrStudioColor? = nil) {
        var out = [CGFloat](repeating: 0, count: 30)
        let done = telegram_qr_palette(0, rgb, rgb.count * 4, &out, 240) == TELEGRAM_RUST_DONE
        assert(done, "qr-writer gave no palette")
        let colors = stride(from: 0, to: 30, by: 3).map { QrStudioColor(out[$0], out[$0 + 1], out[$0 + 2]) }
        self.id = id
        self.name = "\(name)-\(rgb[0] & 0xffffff)-\(rgb[1] & 0xffffff)"
        self.colors = Array(colors.prefix(9))
        self.ink = ink ?? colors[9]
    }

    static func profile(id: Int32, center: UInt32, edge: UInt32) -> QrStudioPalette {
        QrStudioPalette(id: id, name: "profile-\(id)", rgb: [center, edge])
    }

    static func backdrop(id: Int32, center: UInt32, edge: UInt32, pattern: UInt32, text: UInt32) -> QrStudioPalette {
        QrStudioPalette(id: id, name: "backdrop-\(id)", rgb: [center, edge, pattern, text], ink: id == blackBackdropId ? QrStudioColor(0.02, 0.02, 0.025) : nil)
    }

    static let blackBackdropId: Int32 = 0
    static let fallback = QrStudioPalette.backdrop(id: blackBackdropId, center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91)
}

func qrStudioSwatchPixels(colors: [QrStudioColor], side: Int) -> [UInt8] {
    guard colors.count == 9, side > 1 else { return [] }
    let input = colors.flatMap { [$0.r, $0.g, $0.b] }
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    let count = pixels.count
    return telegram_qr_swatch(UInt64(side), input, input.count * 8, &pixels, count) == TELEGRAM_RUST_DONE ? pixels : []
}
