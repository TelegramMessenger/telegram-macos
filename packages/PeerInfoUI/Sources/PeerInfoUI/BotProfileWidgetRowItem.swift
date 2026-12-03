import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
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

enum BotProfileWidgetPolicy {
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

    static func deviceSafeArea() -> WidgetSafeArea {
        return WidgetSafeArea()
    }

    static let navigationBarHeight = NavigationBarStyle.defaultHeight
    static let cardInset: CGFloat = 8
    static let cardCornerRadius: CGFloat = 20

    static func contentSafeArea() -> WidgetContentSafeArea {
        return WidgetContentSafeArea(top: Double(navigationBarHeight))
    }

    static func viewportHeight(profileHeight: CGFloat) -> CGFloat {
        return max(profileHeight - cardInset * 2, 1)
    }
}

final class BotProfileWidgetHeight {
    private let layout: (CGFloat) -> CGFloat
    private let observe: (@escaping () -> Void) -> Disposable
    private let observer = MetaDisposable()
    private var isObserving = false
    private weak var row: HostedRowItem?
    private(set) var width: CGFloat = 0
    private(set) var value: CGFloat = 0

    init(layout: @escaping (CGFloat) -> CGFloat, observe: @escaping (@escaping () -> Void) -> Disposable) {
        self.layout = layout
        self.observe = observe
    }

    deinit {
        observer.dispose()
    }

    func measure(width: CGFloat) {
        self.width = width
        value = layout(width)
    }

    func attach(_ row: HostedRowItem) {
        self.row = row
        guard !isObserving else {
            return
        }
        isObserving = true
        observer.set(observe { [weak self] in
            self?.contentDidChange()
        })
    }

    func contentDidChange() {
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

final class BotProfileWidgetRowItem: PeerInfoRowItem, HTMLTwidgetRow {
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let context: any AccountContextProtocol
    let peer: TelegramUser
    let openPeer: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void
    private(set) var renderWidth: CGFloat = 0
    private let contentHeight: BotProfileWidgetHeight
    private var viewportHeight: CGFloat?
    private var isLinkPromptShown = false

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, viewType: PeerInfoViewType, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
        self.context = context
        self.peer = peer
        self.openPeer = openPeer
        let widgetContext = HTMLWidgetContext(botProfilePeerId: peer.id, accountPeerId: context.peerId, basePath: context.account.basePath, locale: appCurrentLanguage.languageCode, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium, walletAvailable: ChatNavigationHooks.shared.widgetWalletAvailable(context))
        let state = HTMLWidgetStore.shared.profileState(widget: widget, context: widgetContext, viewportHeight: BotProfileWidgetPolicy.viewportHeight(profileHeight: initialSize.height), safeArea: BotProfileWidgetPolicy.deviceSafeArea(), contentSafeArea: BotProfileWidgetPolicy.contentSafeArea())
        let appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: true)
        self.state = state
        self.appearance = appearance
        self.contentHeight = BotProfileWidgetHeight(layout: { width in
            return state.layout(width: width, appearance: appearance).height
        }, observe: { handler in
            let token = state.addObserver(handler)
            return ActionDisposable {
                DispatchQueue.main.async {
                    state.removeObserver(token)
                }
            }
        })
        super.init(initialSize, height: 1, stableId: stableId, viewType: viewType, inset: NSEdgeInsets())
        installHandlers()
        HTMLWidgetPublicData.shared.attachProfile(state: state, account: context.account, peers: context.engine.peers, botId: peer.id)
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
        return max(contentHeight.value, 1)
    }

    override func ownerDidUpdate() {
        super.ownerDidUpdate()
        if owner != nil {
            contentHeight.attach(self)
        }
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
        contentHeight.measure(width: renderWidth)
        return result
    }

    func updateViewport(height: CGFloat) {
        if let viewportHeight, abs(height - viewportHeight) <= 0.5 {
            return
        }
        viewportHeight = height
        state.configureProfilePage(viewportHeight: height, safeArea: BotProfileWidgetPolicy.deviceSafeArea(), contentSafeArea: BotProfileWidgetPolicy.contentSafeArea())
        contentDidChange()
    }

    func contentDidChange() {
        contentHeight.contentDidChange()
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
            let link = ChatHistoryLink.inApp(for: url.absoluteString as NSString, context: context, peerId: peer.id, messageId: nil, openInfo: openPeer)
            ChatHistoryLink.execute(inapp: link)
        }
    }
}

private final class BotProfileWidgetRowView: HostedRowView {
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

    override func set(item: HostedRowItem, animated: Bool = false) {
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
