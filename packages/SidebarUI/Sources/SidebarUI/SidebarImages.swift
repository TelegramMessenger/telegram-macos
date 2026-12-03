import Cocoa
import TelegramTheme

public func sidebarImage(_ image: SidebarImage) -> NSImage {
    switch image {
    case .iconSharedFolder: return TelegramThemeHooks.shared.image(.iconSharedFolder)
    case .tabsselectTopGray: return TelegramThemeHooks.shared.image(.tabsselectTopGray)
    case .tabsselectTopSystemcol: return TelegramThemeHooks.shared.image(.tabsselectTopSystemcol)
    case .tabsselectLeftGray: return TelegramThemeHooks.shared.image(.tabsselectLeftGray)
    case .tabsselectLeftSystemcol: return TelegramThemeHooks.shared.image(.tabsselectLeftSystemcol)
    case .iconForumTabs: return TelegramThemeHooks.shared.image(.iconForumTabs)
    case .iconForumList: return TelegramThemeHooks.shared.image(.iconForumList)
    }
}
