import LoomApp; import Foundation
import LoomSignalBridge; import TelegramTheme

extension AIAssistantChats {
    public static var tabFooterHeight: CGFloat {
        let floatingAvailable = AIFloatingAssistant.isAvailable
        let floatingShown = AIFloatingAssistant.isShown
        return floatingAvailable && !floatingShown ? 48 : 0
    }

    public static func tabIcons(size: NSSize) -> (normal: LoomPixelImage, selected: LoomPixelImage)? {
        let points = floor(size.height * 0.62)
        guard let normal = Hosts.current.symbol("sparkles", color: theme.colors.text, size: points, weight: .medium),
              let selected = Hosts.current.symbol("sparkles", color: theme.colors.accentIcon, size: points, weight: .medium) else { return nil }
        return (normal, selected)
    }
}
