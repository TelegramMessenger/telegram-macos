import Foundation
import InputDataUI; import ChatCore
import HostedRows
import HTMLBubbles
import Localization
import TelegramTheme
import TelegramUtils
import PlatformServices
import LoomUI
import TelegramCore
import TelegramLinks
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

private final class BotProfileWidgetLinkHandler {
    private let context: any AccountContextProtocol
    private let peer: TelegramUser
    private let openPeer: (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void
    private var isLinkPromptShown = false

    public init(context: any AccountContextProtocol, peer: TelegramUser, openPeer: @escaping (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void) {
        self.context = context
        self.peer = peer
        self.openPeer = openPeer
    }

    func handle(_ action: HTMLWidgetAction) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !isLinkPromptShown else {
            return
        }
        switch action {
        case let .openLink(url):
            isLinkPromptShown = true
            let header = L.inAppLinks.confirmOpenExternalHeader, information = L.inAppLinks.confirmOpenExternalNew(url.absoluteString), action = L.inAppLinks.confirmOpenExternalOK
            func open() {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: header, information: information, action: action, blockedInformation: L.lockdown.blockedLinks) { [weak self] confirmed in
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
                let peerId = EnginePeer.Id(rawId)
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks) { [weak self] confirmed in
                    if confirmed { self?.openPeer(peerId, peerId.namespace != Namespaces.Peer.CloudUser, nil, nil) }
                }
                return
            }
            inApp(for: url.absoluteString as NSString, context: context, peerId: peer.id, messageId: nil, openInfo: openPeer).open()
        }
    }
}

final class PeerInfoBotProfileWidgetRowItem: HostedRowItem, HTMLTwidgetRow, PeerInfoBotProfileWidgetRow {
    let htmlTwidgetState: HTMLBubbleState
    let htmlTwidgetAppearance: HTMLBubbleAppearance
    private let context: any AccountContextProtocol
    private let peer: TelegramUser
    private let linkHandler: BotProfileWidgetLinkHandler
    private let contentHeight: BotProfileWidgetHeight
    private var viewportHeight: CGFloat?
    private var widget: HTMLInteractiveBubble?

    init?(_ initialSize: CGSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, openPeer: @escaping (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void) {
        guard let wallet = HTMLWidgetWallet.openProfile else { return nil }
        self.context = context
        self.peer = peer
        self.linkHandler = BotProfileWidgetLinkHandler(context: context, peer: peer, openPeer: openPeer)
        let widgetContext = HTMLWidgetContext(botProfilePeerId: peer.id, accountPeerId: context.peerId, basePath: context.account.basePath, locale: appCurrentLanguage.languageCode, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium, walletAvailable: ChatNavigationHooks.widgetWalletAvailable(context))
        let state = HTMLWidgetStore.shared.profileState(widget: widget, context: widgetContext, viewportHeight: BotProfileWidgetPolicy.viewportHeight(profileHeight: initialSize.height), safeArea: .init(), contentSafeArea: .init(top: BotProfileWidgetPolicy.contentSafeAreaTop))
        let appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: true)
        htmlTwidgetState = state
        htmlTwidgetAppearance = appearance
        self.contentHeight = BotProfileWidgetHeight(layout: { width in
            return state.layout(width: width, appearance: appearance).height
        }, observe: { handler in
            let token = state.addObserver(handler)
            return ActionDisposable {
                DispatchQueue.main.async { state.removeObserver(token) }
            }
        })
        super.init(initialSize, stableId: stableId)
        _ = self.makeSize(initialSize.width)
        state.widgetActionHandler = { [weak self] _, action in self?.linkHandler.handle(action) }
        state.widgetRequestHandler = { [weak self] request, complete in
            guard let self else { return }
            guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !request.wallet || ChatNavigationHooks.widgetWalletAvailable(self.context) else {
                complete(.failure(.notAllowed))
                return
            }
            _ = self.context.engine.peers.requestBotProfileWidgetQueryAnswer(botId: self.peer.id, data: Data(request.data.utf8), queryType: .data(withWallet: request.wallet)).start(next: { data in
                complete(.success(.init(result: data.flatMap { String(data: $0, encoding: .utf8) })))
            }, error: { error in
                switch error {
                case .timeout: complete(.failure(.timeout))
                case .rateLimited: complete(.failure(.rateLimited))
                case .failed: complete(.failure(.failed))
                }
            })
        }
        state.widgetWalletHandler = { [weak self] call, complete in
            guard #available(macOS 10.15, *), LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                complete(.failure(.notAllowed))
                return
            }
            guard let self else {
                complete(.failure(.failed))
                return
            }
            wallet(self.context, self.peer, call, complete)
        }
        state.widgetCopyHandler = { [weak self] text in
            guard let self else { return }
            Platform.current.pasteboard.copy(text)
            LoomAppUI.toast(text, for: self.context.window)
        }
        HTMLWidgetPublicData.shared.attachProfile(state: state, account: context.account, peers: context.engine.peers, botId: peer.id)
    }

    override var canBeAnchor: Bool { false }
    var htmlTwidgetWidth: CGFloat { contentHeight.width }

    override var height: CGFloat { max(contentHeight.value, 1) }

    override func ownerDidUpdate() {
        super.ownerDidUpdate()
        if owner != nil { contentHeight.attach(self) }
    }

    override var accessibilityLabel: String? {
        return peer.displayTitle
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let renderWidth = floor(max(width, 40))
        _ = htmlTwidgetState.prepareTwidget(appearance: htmlTwidgetAppearance, width: renderWidth, wait: 0.025)
        contentHeight.measure(width: renderWidth)
        return result
    }

    func updateViewport(height: CGFloat) {
        if let viewportHeight, abs(height - viewportHeight) <= 0.5 { return }
        viewportHeight = height
        htmlTwidgetState.configureProfilePage(viewportHeight: height, safeArea: .init(), contentSafeArea: .init(top: BotProfileWidgetPolicy.contentSafeAreaTop))
        contentHeight.contentDidChange()
    }

    func mountWidget() -> LoomNativeControl? {
        guard let bubble = HTMLInteractiveBubble() else { return nil }
        bind(bubble)
        return LoomDocumentModalView.HostedControl(view: bubble.view)
    }

    func refreshWidget() { widget?.update(state: htmlTwidgetState, appearance: htmlTwidgetAppearance, maxWidth: htmlTwidgetWidth) }

    func adoptWidget(from previous: PeerInfoBotProfileWidgetRow) {
        guard let previous = previous as? PeerInfoBotProfileWidgetRowItem, previous !== self, let bubble = previous.widget else { return }
        previous.widget = nil
        bind(bubble)
    }

    private func bind(_ bubble: HTMLInteractiveBubble) {
        widget = bubble
        bubble.onContentChanged = { [weak self] _, _ in
            self?.contentHeight.contentDidChange()
        }
        refreshWidget()
    }
}
