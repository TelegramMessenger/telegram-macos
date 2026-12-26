import AppWiring
import Foundation
import PlatformServices
import WalletUI
import LoomUI
import Postbox
import TelegramCore
import TelegramCoreBackend
import SwiftSignalKit
import FeatureScreensUI
import TelegramMedia
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import GalleryUI
import HostedRows
import HTMLBubbles
import InputDataUI
import LockdownMode
import PeerInfoUI
import PeerMediaUI
import StarsUI
import StoriesUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import WebAppUI
import WidgetSandbox

private final class PeerInfoBotProfileWidgetRowItem: HostedRowItem, HTMLTwidgetRow, PeerInfoBotProfileWidgetRow {
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let context: any AccountContextProtocol
    let peer: TelegramUser
    private let linkHandler: BotProfileWidgetLinkHandler
    private(set) var renderWidth: CGFloat = 0
    private let contentHeight: BotProfileWidgetHeight
    private var viewportHeight: CGFloat?
    private var widget: HTMLInteractiveBubble?

    init(_ initialSize: CGSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
        self.context = context
        self.peer = peer
        self.linkHandler = BotProfileWidgetLinkHandler(context: context, peer: peer, openPeer: openPeer)
        let widgetContext = HTMLWidgetContext(botProfilePeerId: peer.id, accountPeerId: context.peerId, basePath: context.account.basePath, locale: appCurrentLanguage.languageCode, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium, walletAvailable: Self.isWalletAvailable(context))
        let state = HTMLWidgetStore.shared.profileState(widget: widget, context: widgetContext, viewportHeight: BotProfileWidgetPolicy.viewportHeight(profileHeight: initialSize.height), safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea(top: BotProfileWidgetPolicy.contentSafeAreaTop))
        let appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: true)
        self.state = state
        self.appearance = appearance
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
        installHandlers()
        HTMLWidgetPublicData.shared.attachProfile(state: state, account: context.account, peers: context.engine.peers, botId: peer.id)
    }

    override var canBeAnchor: Bool { false }
    var htmlTwidgetState: HTMLBubbleState { state }
    var htmlTwidgetAppearance: HTMLBubbleAppearance { appearance }
    var htmlTwidgetWidth: CGFloat { renderWidth }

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
        renderWidth = floor(max(width, 40))
        _ = state.prepareTwidget(appearance: appearance, width: renderWidth, wait: 0.025)
        contentHeight.measure(width: renderWidth)
        return result
    }

    func updateViewport(height: CGFloat) {
        if let viewportHeight, abs(height - viewportHeight) <= 0.5 { return }
        viewportHeight = height
        state.configureProfilePage(viewportHeight: height, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea(top: BotProfileWidgetPolicy.contentSafeAreaTop))
        contentHeight.contentDidChange()
    }

    func mountWidget() -> LoomNativeControl? {
        guard let bubble = HTMLInteractiveBubble() else { return nil }
        bind(bubble)
        return LoomDocumentModalView.HostedControl(view: bubble.view)
    }

    func refreshWidget() { widget?.update(state: state, appearance: appearance, maxWidth: renderWidth) }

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

    private static func isWalletAvailable(_ context: any AccountContextProtocol) -> Bool {
        guard #available(macOS 10.15, *) else { return false }
        return widgetWalletAvailable(context)
    }

    private func installHandlers() {
        let botId = peer.id
        state.widgetActionHandler = { [weak self] _, action in
            switch action {
            case let .openLink(url): self?.linkHandler.handle(.openLink(url))
            case let .openTelegramLink(url): self?.linkHandler.handle(.openTelegramLink(url))
            }
        }
        state.widgetRequestHandler = { [weak self] request, complete in self?.perform(request: request, botId: botId, complete: complete) }
        state.widgetWalletHandler = { [weak self] call, complete in
            guard #available(macOS 10.15, *), LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                complete(.failure(.notAllowed))
                return
            }
            guard let self else {
                complete(.failure(.failed))
                return
            }
            openProfileWidgetWallet(context: self.context, bot: self.peer, call: call.checked) { complete($0.map(WidgetRequestAnswer.init(result:))) }
        }
        state.widgetCopyHandler = { [weak self] text in
            guard let self else { return }
            Platform.current.pasteboard.copy(text)
            LoomAppUI.toast(text, for: self.context.window)
        }
    }

    private func perform(request: WidgetRequest, botId: PeerId, complete: @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !request.wallet || Self.isWalletAvailable(context) else {
            complete(.failure(.notAllowed))
            return
        }
        _ = context.engine.peers.requestBotProfileWidgetQueryAnswer(botId: botId, data: Data(request.data.utf8), queryType: .data(withWallet: request.wallet)).start(next: { data in
            complete(.success(WidgetRequestAnswer(result: data.flatMap { String(data: $0, encoding: .utf8) })))
        }, error: { error in
            switch error {
            case .timeout: complete(.failure(.timeout))
            case .rateLimited: complete(.failure(.rateLimited))
            case .failed: complete(.failure(.failed))
            }
        })
    }
}

func installPeerInfoUIHooks() {
    AppHooks.installProfile(AccountContext.self) { hooks in
        hooks.makeBotProfileWidgetRow = PeerInfoBotProfileWidgetRowItem.init
    }
}
