import Foundation
import Strings
@_exported import struct PlatformServices.PlatformColor
import PlatformServices
#if os(macOS)
@_exported import PlatformColorMac
#endif

public extension PlatformColor {
    static let clear = PlatformColor(red: 0, green: 0, blue: 0, alpha: 0)
    static let black = PlatformColor(0x000000)
    static let white = PlatformColor(0xffffff)
    static let accent = PlatformColor(0x2481cc)
    static let blackTransparent = PlatformColor(0x000000, 0.6)
    static let text = PlatformColor.black
    static let selectText = PlatformColor(0xeaeaea)
    static let grayBackground = PlatformColor(0xf4f4f4)
    static let grayText = PlatformColor(0x999999)

    init(_ rgb: UInt32, _ alpha: CGFloat = 1) {
        self.init(red: CGFloat(rgb >> 16 & 0xff) / 255, green: CGFloat(rgb >> 8 & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: alpha)
    }

    init(rgb: UInt32, alpha: CGFloat = 1) { self.init(rgb, alpha) }
    init(argb: UInt32) { self.init(argb, CGFloat(argb >> 24) / 255) }
    init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }

    init?(hexString: String) {
        guard let color = HexColorLiteral.components(hexString) else { return nil }
        self.init(color.rgb, CGFloat(color.alpha))
    }

    init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        let sector = (hue >= 1 ? 0 : max(0, hue)) * 6, fraction = sector - sector.rounded(.down)
        let low = brightness * (1 - saturation), falling = brightness * (1 - saturation * fraction), rising = brightness * (1 - saturation * (1 - fraction))
        let rgb = [(brightness, rising, low), (falling, brightness, low), (low, brightness, rising), (low, falling, brightness), (rising, low, brightness), (brightness, low, falling)][Int(sector)]
        self.init(red: max(0, min(1, rgb.0)), green: max(0, min(1, rgb.1)), blue: max(0, min(1, rgb.2)), alpha: alpha)
    }

    static func average(of colors: [PlatformColor]) -> PlatformColor {
        let sums = colors.reduce(into: [0, 0, 0, 0] as [CGFloat]) { sums, color in
            for (index, value) in (color.channels + [color.alpha]).enumerated() { sums[index] += value }
        }.map { $0 / CGFloat(colors.count) }
        return PlatformColor(red: sums[0], green: sums[1], blue: sums[2], alpha: sums[3])
    }

    var sRGB: PlatformColor {
        if space == .sRGB { return self }
        if space == CalibratedRGB.space {
            let rgb = CalibratedRGB.decode(channels)
            return PlatformColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: alpha)
        }
        #if os(macOS)
        if let converted = convertedToSRGBUsingColorSync() { return converted }
        #endif
        return convertedToSRGB() ?? PlatformColor(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    private var channels: [CGFloat] { components.count == 4 ? Array(components.prefix(3)) : Array(repeating: components.first ?? 0, count: 3) }

    var redComponent: CGFloat { channels[0] }
    var greenComponent: CGFloat { channels[1] }
    var blueComponent: CGFloat { channels[2] }
    var alphaComponent: CGFloat { alpha }
    func withAlphaComponent(_ alpha: CGFloat) -> PlatformColor { PlatformColor(space: space, components: components.dropLast() + [alpha]) }
    var highlighted: PlatformColor { withAlphaComponent(0.8) }

    var argb: UInt32 { byte(alpha) << 24 | rgb }
    var rgb: UInt32 { sRGB.channels.reduce(0) { $0 << 8 | byte($1) } }
    private func byte(_ value: CGFloat) -> UInt32 { UInt32(max(0, min(255, value * 255))) }
    private static func hexByte(_ value: CGFloat) -> String { String(format: "%02X", UInt32((max(0, min(1, value)) * 255).rounded())) }

    var hexString: String {
        let rgb = sRGB.channels.map(Self.hexByte).joined()
        return alpha < 1 ? "#\(rgb):\(String(format: "%.2f", max(Double(alpha), 0)))" : "#" + rgb
    }

    var loomSRGBHex: String { loomSRGBHex() }

    func loomSRGBHex(uppercase: Bool = true) -> String {
        let hex = sRGB.components.map(Self.hexByte).joined()
        return "#" + (uppercase ? hex : hex.lowercased())
    }

    var lightness: CGFloat {
        let rgb = channels
        return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
    }

    var hsb: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let rgb = channels, (red, green, blue) = (rgb[0], rgb[1], rgb[2]), high = max(red, green, blue), range = high - min(red, green, blue)
        guard range > 1e-5 else { return (0, 0, high) }
        let sector = high == red ? (green - blue) / range : high == green ? (blue - red) / range + 2 : (red - green) / range + 4
        return ((sector <= 0 ? sector + 6 : sector) / 6, range / high, high)
    }

    func isTooCloseHSV(to color: PlatformColor) -> Bool {
        let (own, other) = (hsb, color.hsb)
        return abs(own.hue + own.saturation + own.brightness - other.hue - other.saturation - other.brightness) < 0.005
    }

    var brightnessAdjustedColor: PlatformColor { lightness > 0.7 ? .black : .white }

    var readableInk: PlatformColor {
        func luminance(_ color: PlatformColor) -> CGFloat {
            let color = color.sRGB
            let y = 0.2126729 * pow(color.redComponent, 2.4) + 0.7151522 * pow(color.greenComponent, 2.4) + 0.0721750 * pow(color.blueComponent, 2.4)
            return y < 0.022 ? y + pow(0.022 - y, 1.414) : y
        }
        let ground = luminance(self)
        func contrast(_ ink: PlatformColor) -> CGFloat {
            let text = luminance(ink)
            guard abs(ground - text) >= 0.0005 else { return 0 }
            let difference = ground > text ? (pow(ground, 0.56) - pow(text, 0.57)) * 1.14 : (pow(text, 0.62) - pow(ground, 0.65)) * 1.14
            return difference < 0.1 ? 0 : (difference - 0.027) * 100
        }
        let white = PlatformColor(0xffffff), black = PlatformColor(0x000000)
        let onWhite = contrast(white)
        return onWhite < 45 && contrast(black) > onWhite + 15 ? black : white
    }

    func withMultiplied(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> PlatformColor {
        let own = hsb
        return PlatformColor(hue: min(1, own.hue * hue), saturation: min(1, own.saturation * saturation), brightness: min(1, own.brightness * brightness), alpha: alpha)
    }

    func lighter(amount: CGFloat = 0.15) -> PlatformColor { PlatformColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness * (1 + amount), alpha: alpha) }
    func darker(amount: CGFloat = 0.15) -> PlatformColor { lighter(amount: -amount) }

    func blended(withFraction fraction: CGFloat, of color: PlatformColor) -> PlatformColor {
        if color.space == space && color.components == components { return self }
        return PlatformColor(space: CalibratedRGB.space, components: zip(calibrated + [alpha], color.calibrated + [color.alpha]).map { $0 + ($1 - $0) * fraction })
    }

    private var calibrated: [CGFloat] { space == CalibratedRGB.space ? channels : CalibratedRGB.encode(sRGB.channels) }
}

private enum CalibratedRGB {
    static let space = PlatformColorSpace.named("kCGColorSpaceGenericRGB")
    private static let fromStandard: [[CGFloat]] = [[0.9748597, 0.0272937, -0.0021534], [-0.0200081, 1.0542304, -0.0342223], [0.0016837, 0.0015554, 0.9967609]]
    private static let toStandard: [[CGFloat]] = inverse(fromStandard)

    private static func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    private static func standard(_ value: CGFloat) -> CGFloat { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }

    static func encode(_ rgb: [CGFloat]) -> [CGFloat] { apply(fromStandard, rgb.map(linear)).map { value -> CGFloat in min(value * 16, pow(value, 1 / 1.8)) } }
    static func decode(_ rgb: [CGFloat]) -> [CGFloat] { apply(toStandard, rgb.map { value -> CGFloat in max(value / 16, pow(value, 1.8)) }).map(standard) }

    private static func apply(_ matrix: [[CGFloat]], _ vector: [CGFloat]) -> [CGFloat] {
        matrix.map { min(1, max(0, $0[0] * vector[0] + $0[1] * vector[1] + $0[2] * vector[2])) }
    }

    private static func inverse(_ m: [[CGFloat]]) -> [[CGFloat]] {
        func minor(_ row: Int, _ column: Int) -> CGFloat {
            let (a, b, c, d) = ((row + 1) % 3, (row + 2) % 3, (column + 1) % 3, (column + 2) % 3)
            return m[a][c] * m[b][d] - m[a][d] * m[b][c]
        }
        let determinant = (0 ..< 3).reduce(0) { $0 + m[0][$1] * minor(0, $1) }
        return (0 ..< 3).map { row in (0 ..< 3).map { minor($0, row) / determinant } }
    }
}

public extension CGFloat {
    static var cornerRadius: CGFloat { 5 }
    static var borderSize: CGFloat { 1 }
}
