import LoomCore; import Foundation
import LoomUI; import TelegramTheme

extension AIAssistantChats {
    public static var tabFooterHeight: CGFloat {
        let floatingAvailable = AIFloatingAssistant.isAvailable
        let floatingShown = AIFloatingAssistant.isShown
        return floatingAvailable && !floatingShown ? 48 : 0
    }

    public static func tabIcons(size: NSSize) -> (normal: LoomPixelImage, selected: LoomPixelImage)? {
        guard #available(macOS 11.0, *), let symbol = LoomImage(symbol: "sparkles", size: floor(size.height * 0.62), weight: .medium) else {
            return nil
        }
        return (symbol.precomposed(theme.colors.text.cgColor), symbol.precomposed(theme.colors.accentIcon.cgColor))
    }
}
