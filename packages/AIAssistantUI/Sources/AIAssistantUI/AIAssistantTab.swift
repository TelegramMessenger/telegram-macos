import Cocoa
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
        return (symbol.precomposed(theme.colors.text), symbol.precomposed(theme.colors.accentIcon))
    }
}
