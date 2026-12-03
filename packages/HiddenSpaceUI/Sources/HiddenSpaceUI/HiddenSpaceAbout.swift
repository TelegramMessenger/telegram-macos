import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext

public struct HiddenSpaceAboutFeature {
    public let icon: CGImage
    public let title: String
    public let description: String
}

public enum HiddenSpaceAbout {
    public static var present: ((any AccountContextProtocol) -> Void)?

    public static func show(context: any AccountContextProtocol) {
        HiddenSpaceAbout.present?(context)
    }

    public static var title: String {
        return L.hiddenChats.phraseTitle
    }

    public static var description: String {
        return L.hiddenChats.aboutDescription
    }

    public static var features: [HiddenSpaceAboutFeature] {
        return [
            HiddenSpaceAboutFeature(icon: icon("eye.slash.fill"), title: L.hiddenChats.aboutOutOfSightTitle, description: L.hiddenChats.aboutOutOfSightText),
            HiddenSpaceAboutFeature(icon: icon("key.fill"), title: L.hiddenChats.aboutPhraseTitle, description: L.hiddenChats.aboutPhraseText),
            HiddenSpaceAboutFeature(icon: icon("laptopcomputer"), title: L.hiddenChats.aboutThisMacTitle, description: L.hiddenChats.aboutThisMacText),
            HiddenSpaceAboutFeature(icon: icon("square.stack.3d.up.fill"), title: L.hiddenChats.aboutSpacesTitle, description: L.hiddenChats.aboutSpacesText),
            HiddenSpaceAboutFeature(icon: icon("phone.down.fill"), title: L.hiddenChats.aboutCallsTitle, description: L.hiddenChats.aboutCallsText),
            HiddenSpaceAboutFeature(icon: icon("exclamationmark.triangle.fill", color: NSColor(red: 0xFF / 255.0, green: 0x95 / 255.0, blue: 0x00 / 255.0, alpha: 1)), title: L.hiddenChats.aboutForgetTitle, description: L.hiddenChats.aboutForgetText),
            HiddenSpaceAboutFeature(icon: icon("lock.fill"), title: L.hiddenChats.aboutClosesTitle, description: L.hiddenChats.aboutClosesText),
        ]
    }

    public static var footer: String {
        return L.hiddenChats.aboutFooter
    }

    private static func icon(_ symbol: String, color customColor: NSColor? = nil) -> CGImage {
        let color = customColor ?? theme.colors.accent
        if #available(macOS 11.0, *), let rendered = renderSymbol(symbol, color: color) {
            return rendered
        }
        return TelegramThemeHooks.shared.image(.iconOptionLock).precomposed(color)
    }

    @available(macOS 11.0, *)
    private static func renderSymbol(_ name: String, color: NSColor) -> CGImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return nil
        }
        let symbol = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)) ?? base
        let side: CGFloat = 24
        let scale: CGFloat = System.backingScale
        let pixels = Int(side * scale)
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        let symbolSize = symbol.size
        let fit = min(side / max(symbolSize.width, 1), side / max(symbolSize.height, 1), 1)
        let drawSize = NSSize(width: symbolSize.width * fit, height: symbolSize.height * fit)
        let rect = NSRect(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2, width: drawSize.width, height: drawSize.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}
