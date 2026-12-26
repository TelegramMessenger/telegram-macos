import Foundation
import InputDataUI; import ChatCore
import HostedRows
import PlatformServices
import LoomUI
import TelegramCore
import TelegramLinks
import Postbox
import SwiftSignalKit
import TelegramContext
import ChatModeTypes
import LockdownDialogs
import LockdownMode

public enum BotProfileWidgetPolicy {
    static func privacyPolicyURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    public static let navigationBarHeight = ContainerLayout.metric("bar")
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
    func mountWidget() -> LoomNativeControl?
    func refreshWidget()
    func adoptWidget(from previous: PeerInfoBotProfileWidgetRow)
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
            let header = L.inAppLinks.confirmOpenExternalHeader, information = L.inAppLinks.confirmOpenExternalNew(url.absoluteString), action = L.inAppLinks.confirmOpenExternalOK
            func open() {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: header, information: information, action: action, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { [weak self] confirmed in
                    self?.isLinkPromptShown = false
                    if confirmed { Platform.current.workspace.open(url) }
                }
            }
            guard LockdownMode.effectiveRule(for: .links, scope: .extended) == .allow else { return open() }
            LoomAppUI.ask(information, title: header, ok: action, cancel: L.modal.cancel, for: context.window) { [weak self] in
                self?.isLinkPromptShown = false
                if $0.ok { open() }
            }
        case let .openTelegramLink(url):
            if let rawId = telegramPeerIdLink(url) {
                let peerId = PeerId(rawId)
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { [weak self] confirmed in
                    if confirmed { self?.openPeer(peerId, peerId.namespace != Namespaces.Peer.CloudUser, nil, nil) }
                }
                return
            }
            ChatHistoryLink.execute(inapp: ChatHistoryLink.inApp(for: url.absoluteString as NSString, context: context, peerId: peer.id, messageId: nil, openInfo: openPeer))
        }
    }
}
