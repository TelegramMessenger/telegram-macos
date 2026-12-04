import AppKit

public typealias EnginePeer = Int
public typealias RequestWebViewError = Int

let appName = "Telegram"

struct FixturePalette {
    let background = NSColor.white
    let listBackground = NSColor.lightGray
    let grayText = NSColor.gray
    let darkGrayText = NSColor.darkGray
}

let dayClassicPalette = FixturePalette()
let darkPalette = FixturePalette()

enum theme {
    static let colors = FixturePalette()
}

enum WebpageModalImages {
    static func iconImage(for name: String) -> NSImage? { nil }
}

extension NSImage {
    var backingSize: CGSize { size }
}

extension NSColor {
    convenience init(_ rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    var lightness: CGFloat { usingColorSpace(.sRGB)?.brightnessComponent ?? 0 }
    func darker() -> NSColor { shadow(withLevel: 0.1) ?? self }
}

enum FixtureFontSize {
    case title
}

extension NSFont {
    static func normal(_ size: FixtureFontSize) -> NSFont { systemFont(ofSize: 14) }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.foregroundColor: color, .font: font])
    }
}

func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat {
    floor(value * scale) / scale
}
