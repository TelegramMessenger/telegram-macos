import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import ChatModeTypes
import AlertsUI
import LockdownDialogs
import LockdownMode

enum BotProfileWidgetMenuItem: Equatable {
    case viewInfo
    case viewWidget
    case openChat
    case search
    case mute(isMuted: Bool)
    case invite
    case share
    case stopBot(isBlocked: Bool)
    case privacyPolicy
    case report
}

public enum BotProfileWidgetPolicy {
    static func menuItems(isSelf: Bool, isMuted: Bool, isBlocked: Bool, hasUsername: Bool, showsInfo: Bool = false) -> [BotProfileWidgetMenuItem] {
        var items: [BotProfileWidgetMenuItem] = [showsInfo ? .viewWidget : .viewInfo, .openChat, .search]
        guard !isSelf else {
            return items
        }
        items.append(.mute(isMuted: isMuted))
        items.append(.invite)
        if hasUsername {
            items.append(.share)
        }
        items.append(.privacyPolicy)
        items.append(.report)
        items.append(.stopBot(isBlocked: isBlocked))
        return items
    }

    static func needsNewHost(previous: BotProfileWidget?, next: BotProfileWidget) -> Bool {
        guard let previous else {
            return true
        }
        return previous.payload != next.payload || previous.canQuery != next.canQuery || previous.backgroundQuery != next.backgroundQuery
    }

    static func privacyPolicyURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    public static let navigationBarHeight = NavigationBarStyle.defaultHeight
    public static let cardInset: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 20

    public static var contentSafeAreaTop: Double {
        return Double(navigationBarHeight)
    }

    public static func viewportHeight(profileHeight: CGFloat) -> CGFloat {
        return max(profileHeight - cardInset * 2, 1)
    }
}

public final class BotProfileWidgetHeight {
    private let layout: (CGFloat) -> CGFloat
    private let observe: (@escaping () -> Void) -> Disposable
    private let observer = MetaDisposable()
    private var isObserving = false
    private weak var row: HostedRowItem?
    public private(set) var width: CGFloat = 0
    public private(set) var value: CGFloat = 0

    public init(layout: @escaping (CGFloat) -> CGFloat, observe: @escaping (@escaping () -> Void) -> Disposable) {
        self.layout = layout
        self.observe = observe
    }

    deinit {
        observer.dispose()
    }

    public func measure(width: CGFloat) {
        self.width = width
        value = layout(width)
    }

    public func attach(_ row: HostedRowItem) {
        self.row = row
        guard !isObserving else {
            return
        }
        isObserving = true
        observer.set(observe { [weak self] in
            self?.contentDidChange()
        })
    }

    public func contentDidChange() {
        guard let row, row.owner != nil, width > 0 else {
            return
        }
        let height = layout(width)
        if abs(height - value) > 0.5 {
            value = height
            row.noteHeightOfRow(animated: false)
        }
    }
}

public protocol PeerInfoBotProfileWidgetRow: AnyObject {
    func updateViewport(height: CGFloat)
}

public enum PeerInfoBotProfileWidgetAction {
    case openLink(URL)
    case openTelegramLink(URL)
}

public final class BotProfileWidgetLinkHandler {
    private let context: any AccountContextProtocol
    private let peer: TelegramUser
    private let openPeer: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void
    private var isLinkPromptShown = false

    public init(context: any AccountContextProtocol, peer: TelegramUser, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
        self.context = context
        self.peer = peer
        self.openPeer = openPeer
    }

    public func handle(_ action: PeerInfoBotProfileWidgetAction) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !isLinkPromptShown else {
            return
        }
        switch action {
        case let .openLink(url):
            isLinkPromptShown = true
            let done: () -> Void = { [weak self] in
                self?.isLinkPromptShown = false
            }
            if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inAppLinks.confirmOpenExternalHeader, information: L.inAppLinks.confirmOpenExternalNew(url.absoluteString), action: L.inAppLinks.confirmOpenExternalOK, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                    done()
                    if confirmed { NSWorkspace.shared.open(url) }
                }
                return
            }
            verifyAlert_button(for: context.window, header: L.inAppLinks.confirmOpenExternalHeader, information: L.inAppLinks.confirmOpenExternalNew(url.absoluteString), ok: L.inAppLinks.confirmOpenExternalOK, cancel: L.modal.cancel, successHandler: { _ in
                confirmLockdownCategory(for: self.context.window, category: .links, scope: .extended, title: L.inAppLinks.confirmOpenExternalHeader, information: L.inAppLinks.confirmOpenExternalNew(url.absoluteString), action: L.inAppLinks.confirmOpenExternalOK, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                    done()
                    if confirmed { NSWorkspace.shared.open(url) }
                }
            }, cancelHandler: done, onDeinit: done)
        case let .openTelegramLink(url):
            if url.host == "t.me", url.path.hasPrefix("/@id"), let rawId = Int64(url.path.dropFirst("/@id".count)), rawId > 0 {
                let peerId = PeerId(rawId)
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { [weak self] confirmed in
                    if confirmed { self?.openPeer(peerId, peerId.namespace != Namespaces.Peer.CloudUser, nil, nil) }
                }
                return
            }
            PeerInfoUIHooks.shared.executeInAppLink(url.absoluteString, context, peer.id, openPeer)
        }
    }
}
