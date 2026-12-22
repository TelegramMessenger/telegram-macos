import PlatformServices; import Foundation; import LoomAppKit
import LoomUI
import SwiftSignalKit
import TelegramContext
import LocalAnimations

public final class TabAnimatedItem {
    public enum Icon {
        case sticker(LocalAnimatedSticker)
        case images(LoomPixelImage, LoomPixelImage)
        case symbol(String?)
    }

    let icon: Icon
    public let controller: LoomScreenHost
    private(set) var unreadCount: Int32?
    var onChange: (() -> Void)?
    public var hoverChanged: ((Bool) -> Void)?
    let menuHandler: ((PlatformInputEvent) -> Void)?
    public var accessibilityTitle: String? { didSet { if oldValue != accessibilityTitle { onChange?() } } }
    private let subscriptions = DisposableSet()
    private(set) var hasMultipleAccounts = false

    public init(_ icon: Icon, controller: LoomScreenHost, badge: Signal<Int32, NoError>? = nil, menuHandler: ((PlatformInputEvent) -> Void)? = nil) {
        self.icon = icon
        self.controller = controller
        self.menuHandler = menuHandler
        if let badge {
            unreadCount = 0
            subscriptions.add(badge.start(next: { [weak self] count in
                self?.unreadCount = count
                self?.onChange?()
            }))
        }
    }

    public convenience init(chats context: any AccountContextProtocol, controller: LoomScreenHost, menuHandler: @escaping (PlatformInputEvent) -> Void) {
        self.init(.sticker(.tab_chats), controller: controller, badge: chatsBadgeCount(context.account, sharedContext: context.sharedContext), menuHandler: menuHandler)
    }

    public convenience init(settings context: any AccountContextProtocol, controller: LoomScreenHost, menuHandler: @escaping (PlatformInputEvent) -> Void) {
        self.init(.sticker(.tab_settings), controller: controller, badge: accountBadgeCount(context.account, sharedContext: context.sharedContext, otherAccounts: true), menuHandler: menuHandler)
        let multiple = context.sharedContext.activeAccounts |> map { $0.accounts.count > 1 } |> distinctUntilChanged
        subscriptions.add((multiple |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.hasMultipleAccounts != value else { return }
            self.hasMultipleAccounts = value
            self.onChange?()
        }))
    }

    deinit {
        subscriptions.dispose()
    }
}
