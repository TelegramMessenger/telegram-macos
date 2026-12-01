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
        return "Hidden Chats" //TODOLANG
    }

    public static var description: String {
        return "Keep some chats out of sight on this Mac. They show up only after you type your phrase in chat search." //TODOLANG
    }

    public static var features: [HiddenSpaceAboutFeature] {
        return [
            HiddenSpaceAboutFeature(icon: icon("eye.slash.fill"), title: "Out of Sight", description: "Hidden chats disappear from your chat list, folders, search, notifications and the Dock badge."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("key.fill"), title: "Opened by a Phrase", description: "Type your phrase in chat search. It is never stored, and server search waits for the check, so the whole phrase never leaves this Mac."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("laptopcomputer"), title: "Only on This Mac", description: "Phrases and hidden chats are kept by this Telegram app on this Mac. They don't sync: your phone and other apps keep showing these chats as usual."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("square.stack.3d.up.fill"), title: "A Space for Each Phrase", description: "Every phrase opens its own set of chats. A new phrase starts empty and never shows chats hidden with another one."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("phone.down.fill"), title: "Silent Calls", description: "Calls from hidden chats are declined quietly while you are outside this mode."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("exclamationmark.triangle.fill", color: NSColor(red: 0xFF / 255.0, green: 0x95 / 255.0, blue: 0x00 / 255.0, alpha: 1)), title: "Don't Forget Your Phrase", description: "It isn't stored anywhere and can't be recovered. Without it, these chats stay hidden on this Mac for good, even if you log out and log back in."), //TODOLANG
            HiddenSpaceAboutFeature(icon: icon("lock.fill"), title: "Closes on Its Own", description: "Press ⌘L to leave at once. Sleep, screen lock or five idle minutes close hidden chats too."), //TODOLANG
        ]
    }

    public static var footer: String {
        return "Hidden chats are still part of your account, and Telegram's servers keep them as usual. On this Mac they stay in Telegram's encrypted database, and anyone who watches you type the phrase can open them." //TODOLANG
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
