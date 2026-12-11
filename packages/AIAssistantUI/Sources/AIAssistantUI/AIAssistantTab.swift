import Cocoa
import TGUIKit
import TelegramTheme

extension AIAssistantChats {
    public static var tabFooterHeight: CGFloat {
        let floatingAvailable = AIFloatingAssistant.isAvailable
        let floatingShown = AIFloatingAssistant.isShown
        return floatingAvailable && !floatingShown ? 48 : 0
    }

    public static func tabIcons(size: NSSize) -> (normal: CGImage, selected: CGImage)? {
        guard #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: floor(size.height * 0.62), weight: .medium)) else {
            return nil
        }
        func render(_ color: NSColor) -> CGImage? {
            let glyph = symbol.precomposed(color, flipVertical: true)
            return generateImage(size, rotatedContext: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                let glyphSize = NSMakeSize(glyph.backingSize.width, glyph.backingSize.height)
                ctx.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
            })
        }
        guard let normal = render(theme.colors.text), let selected = render(theme.colors.accentIcon) else {
            return nil
        }
        return (normal, selected)
    }
}
