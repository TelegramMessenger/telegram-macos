import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import GeneralRows
import HTMLBubbles
import WidgetSandbox
import ChatUI
import ChatModeTypes
import AlertsUI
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

enum BotProfileWidgetPhase: Equatable {
    case start
    case restart
    case openApp
    case message
}

enum BotProfileWidgetPolicy {
    static func menuItems(isSelf: Bool, isMuted: Bool, isBlocked: Bool, hasUsername: Bool, canInvite: Bool, showsInfo: Bool = false) -> [BotProfileWidgetMenuItem] {
        var items: [BotProfileWidgetMenuItem] = [showsInfo ? .viewWidget : .viewInfo, .openChat, .search]
        guard !isSelf else {
            return items
        }
        items.append(.mute(isMuted: isMuted))
        if canInvite {
            items.append(.invite)
        }
        if hasUsername {
            items.append(.share)
        }
        items.append(.privacyPolicy)
        items.append(.report)
        items.append(.stopBot(isBlocked: isBlocked))
        return items
    }

    static func phase(canQuery: Bool, chatIsEmpty: Bool, isBlocked: Bool, hasMainApp: Bool) -> BotProfileWidgetPhase {
        if isBlocked {
            return .restart
        }
        if !canQuery && chatIsEmpty {
            return .start
        }
        return hasMainApp ? .openApp : .message
    }

    static func actionTitle(_ phase: BotProfileWidgetPhase) -> String {
        switch phase {
        case .start:
            return strings().chatInputStartBot
        case .restart:
            return strings().peerInfoRestartBot
        case .openApp:
            return strings().botInfoOpenApp
        case .message:
            return strings().peerInfoActionMessage
        }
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

    static func deviceSafeArea() -> WidgetSafeArea {
        return WidgetSafeArea()
    }

    static let navigationBarHeight = NavigationBarStyle.defaultHeight
    static let cardInset: CGFloat = 8
    static let cardCornerRadius: CGFloat = 20
    static let actionButtonHeight: CGFloat = 40
    static let actionButtonPadding: CGFloat = 12
    static let actionButtonArea = actionButtonHeight + actionButtonPadding * 2

    static func contentSafeArea(navigationOverflow: CGFloat = 0) -> WidgetContentSafeArea {
        return WidgetContentSafeArea(top: Double(navigationBarHeight + max(0, navigationOverflow)), bottom: Double(actionButtonArea))
    }

    static func actionBarFrame(in size: NSSize) -> NSRect {
        return NSMakeRect(0, size.height - actionButtonArea, size.width, actionButtonArea)
    }

    static func actionButtonFrame(in size: NSSize) -> NSRect {
        let width = PeerInfoCardAppearance.cardWidth(for: size.width)
        return NSMakeRect(floor((size.width - width) / 2), size.height - actionButtonArea + actionButtonPadding, width, actionButtonHeight)
    }

    static func viewportHeight(profileHeight: CGFloat) -> CGFloat {
        return max(profileHeight - cardInset * 2, 1)
    }
}

final class BotProfileWidgetRowItem: GeneralRowItem, HTMLTwidgetRow {
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let context: any AccountContextProtocol
    let peer: TelegramUser
    let openPeer: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void
    private(set) var renderWidth: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var viewportHeight: CGFloat?
    private var navigationOverflow: CGFloat = 0
    private var twidgetObserver: Int?
    private var isLinkPromptShown = false

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, viewType: GeneralViewType, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
        self.context = context
        self.peer = peer
        self.openPeer = openPeer
        let widgetContext = HTMLWidgetContext(botProfilePeerId: peer.id, accountPeerId: context.peerId, basePath: context.account.basePath, locale: appCurrentLanguage.languageCode, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium, walletAvailable: ChatNavigationHooks.shared.widgetWalletAvailable(context))
        self.state = HTMLWidgetStore.shared.profileState(widget: widget, context: widgetContext, viewportHeight: BotProfileWidgetPolicy.viewportHeight(profileHeight: initialSize.height), safeArea: BotProfileWidgetPolicy.deviceSafeArea(), contentSafeArea: BotProfileWidgetPolicy.contentSafeArea())
        self.appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: true)
        super.init(initialSize, height: 1, stableId: stableId, viewType: viewType, inset: NSEdgeInsets())
        installHandlers()
        HTMLWidgetPublicData.shared.attachProfile(state: state, account: context.account, peers: context.engine.peers, botId: peer.id)
    }

    deinit {
        if let token = twidgetObserver {
            let state = self.state
            DispatchQueue.main.async {
                state.removeObserver(token)
            }
        }
    }

    var htmlTwidgetState: HTMLBubbleState {
        return state
    }

    var htmlTwidgetAppearance: HTMLBubbleAppearance {
        return appearance
    }

    var htmlTwidgetWidth: CGFloat {
        return renderWidth
    }

    override var height: CGFloat {
        return max(contentHeight, 1)
    }

    override var instantlyResize: Bool {
        return false
    }

    override func viewClass() -> AnyClass {
        return BotProfileWidgetRowView.self
    }

    override var accessibilityLabel: String? {
        return peer.displayTitle
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        renderWidth = floor(max(width, 40))
        _ = state.prepareTwidget(appearance: appearance, width: renderWidth, wait: 0.025)
        observeHeight()
        contentHeight = state.layout(width: renderWidth, appearance: appearance).height
        return result
    }

    private func observeHeight() {
        let observe = { [weak self] in
            guard let self, self.twidgetObserver == nil else {
                return
            }
            self.twidgetObserver = self.state.addObserver { [weak self] in
                self?.contentDidChange()
            }
        }
        if Thread.isMainThread {
            observe()
        } else {
            DispatchQueue.main.async(execute: observe)
        }
    }

    func updateViewport(height: CGFloat, navigationOverflow: CGFloat) {
        if let viewportHeight, abs(height - viewportHeight) <= 0.5, navigationOverflow == self.navigationOverflow {
            return
        }
        viewportHeight = height
        self.navigationOverflow = navigationOverflow
        state.configureProfilePage(viewportHeight: height, safeArea: BotProfileWidgetPolicy.deviceSafeArea(), contentSafeArea: BotProfileWidgetPolicy.contentSafeArea(navigationOverflow: navigationOverflow))
        contentDidChange()
    }

    func contentDidChange() {
        guard table != nil, renderWidth > 0 else {
            return
        }
        let height = state.layout(width: renderWidth, appearance: appearance).height
        if abs(height - contentHeight) > 0.5 {
            contentHeight = height
            noteHeightOfRow(animated: false)
        }
    }

    private func installHandlers() {
        let botId = peer.id
        state.widgetActionHandler = { [weak self] _, action in
            self?.handle(action)
        }
        state.widgetRequestHandler = { [weak self] request, complete in
            self?.perform(request: request, botId: botId, complete: complete)
        }
        state.widgetWalletHandler = { [weak self] call, complete in
            guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                complete(.failure(.notAllowed))
                return
            }
            guard let self else {
                complete(.failure(.failed))
                return
            }
            ChatNavigationHooks.shared.openProfileWidgetWallet(self.context, self.peer, call, complete)
        }
        state.widgetCopyHandler = { [weak self] text in
            guard let self else {
                return
            }
            copyToClipboard(text)
            showModalText(for: self.context.window, text: text)
        }
    }

    private func perform(request: WidgetRequest, botId: PeerId, complete: @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !request.wallet || ChatNavigationHooks.shared.widgetWalletAvailable(context) else {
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

    private func handle(_ action: HTMLWidgetAction) {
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
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: strings().inAppLinksConfirmOpenExternalHeader, information: strings().inAppLinksConfirmOpenExternalNew(url.absoluteString), action: strings().inAppLinksConfirmOpenExternalOK, blockedInformation: "Links are blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
                    done()
                    if confirmed { NSWorkspace.shared.open(url) }
                }
                return
            }
            verifyAlert_button(for: context.window, header: strings().inAppLinksConfirmOpenExternalHeader, information: strings().inAppLinksConfirmOpenExternalNew(url.absoluteString), ok: strings().inAppLinksConfirmOpenExternalOK, cancel: strings().modalCancel, successHandler: { _ in
                confirmLockdownCategory(for: self.context.window, category: .links, scope: .extended, title: strings().inAppLinksConfirmOpenExternalHeader, information: strings().inAppLinksConfirmOpenExternalNew(url.absoluteString), action: strings().inAppLinksConfirmOpenExternalOK, blockedInformation: "Links are blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
                    done()
                    if confirmed { NSWorkspace.shared.open(url) }
                }
            }, cancelHandler: done, onDeinit: done)
        case let .openTelegramLink(url):
            if url.host == "t.me", url.path.hasPrefix("/@id"), let rawId = Int64(url.path.dropFirst("/@id".count)), rawId > 0 {
                let peerId = PeerId(rawId)
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: "Open Link?", information: url.absoluteString, action: "Open Link", blockedInformation: "Links are blocked by your Lockdown Mode settings.") { [weak self] confirmed in //TODOLANG
                    if confirmed { self?.openPeer(peerId, peerId.namespace != Namespaces.Peer.CloudUser, nil, nil) }
                }
                return
            }
            let link = ChatHistoryLink.inApp(for: url.absoluteString as NSString, context: context, peerId: peer.id, messageId: nil, openInfo: openPeer)
            ChatHistoryLink.execute(inapp: link)
        }
    }
}

private final class BotProfileWidgetRowView: TableRowView {
    private let htmlView = HTMLBubbleView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(htmlView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func layout() {
        super.layout()
        htmlView.frame = bounds
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? BotProfileWidgetRowItem else {
            return
        }
        htmlView.onContentChanged = { [weak item] _, _ in
            item?.contentDidChange()
        }
        htmlView.update(state: item.state, appearance: item.appearance, maxWidth: item.renderWidth, rendering: nil)
        needsLayout = true
    }
}
