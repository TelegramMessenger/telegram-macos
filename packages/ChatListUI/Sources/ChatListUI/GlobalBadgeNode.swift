import Cocoa
import TelegramUtils
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramContext
import TelegramTheme
import LoomUI

public func accountBadgeCount(_ account: Account, sharedContext: any SharedAccountContextProtocol, otherAccounts: Bool = false) -> Signal<Int32, NoError> {
    let accounts: Signal<[Account], NoError> = otherAccounts
        ? sharedContext.activeAccountsWithInfo |> map { $0.accounts.map(\.account).filter { $0.id != account.id } }
        : .single([account])
    let manager = sharedContext.accountManager
    return accounts |> mapToSignal { accounts -> Signal<Int32, NoError> in
        guard !accounts.isEmpty else { return .single(0) }
        let counts = combineLatest(accounts.map { renderedTotalUnreadCount(accountManager: manager, postbox: $0.postbox) })
        let exclusions = combineLatest(accounts.map { account in
            excludedPeerIds(account: account) |> distinctUntilChanged |> mapToSignal { excludedUnreadCounts(account: account, peerIds: $0) }
        })
        return combineLatest(counts, appNotificationSettings(accountManager: manager), exclusions) |> map { counts, settings, excluded in
            guard settings.badgeEnabled, !otherAccounts || settings.notifyAllAccounts else { return 0 }
            let hidden = excludedUnreadValue(excluded.flatMap { $0 }, inAppSettings: settings)
            return max(0, counts.reduce(0) { $0 + $1.0 } - hidden)
        }
    } |> deliverOnMainQueue
}

func chatsBadgeCount(_ account: Account, sharedContext: any SharedAccountContextProtocol) -> Signal<Int32, NoError> {
    let count = accountBadgeCount(account, sharedContext: sharedContext)
    return combineLatest(count, chatListFolderSettings(account.postbox)) |> deliverOnMainQueue |> map { total, settings in
        let label = total > 0 ? String(total) : nil
        let application = Platform.current.application
        if application.dockBadgeLabel != label {
            application.dockBadgeLabel = label
            forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext)
        }
        return settings.sidebar ? 0 : total
    }
}

public func forceUpdateStatusBarIconByDockTile(sharedContext: any SharedAccountContextProtocol) {
    if let count = Int(Platform.current.application.dockBadgeLabel ?? "0") {
        var light = true
        if #available(OSX 10.14, *) {
            light = systemAppearance.name == .aqua
        }
        if #available(OSX 11.0, *) {
            light = false
        }
        Queue.mainQueue().async {
            sharedContext.updateStatusBarImage(statusBarIcon(count, light: light, scale: System.backingScale))
        }
    }
}

func statusBarIcon(_ unreadCount: Int, light: Bool, scale: CGFloat) -> NSImage? {
    let icon = TelegramThemeHooks.shared.image(.statusIcon)
    let images = LoomSnapshotImages()
    images.set(icon.precomposed(.white, scale: scale), for: "icon")
    guard let full = LoomArtwork.image("chatlist.status-icon", bundle: .module,
        state: ["unread": .int(unreadCount), "light": .bool(light), "scale": .double(Double(scale)), "icon": .list([.double(icon.size.width), .double(icon.size.height)])],
        images: images, scale: scale, space: CGColorSpaceCreateDeviceRGB()) else { return nil }
    let image = NSImage(cgImage: full, size: NSSize(width: CGFloat(full.width) / scale, height: CGFloat(full.height) / scale))
    image.isTemplate = true
    return image
}
