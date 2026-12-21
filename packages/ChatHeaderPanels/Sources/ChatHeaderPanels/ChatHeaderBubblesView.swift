import Cocoa
import ChatCore
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import PeerPresenceRefresh
import InputDataUI

public final class ChatHeaderBubblesView: InteractionContentViewProtocol {

    public static let bubbleHeight: CGFloat = 40
    public static let topInset: CGFloat = 12
    public static let bottomInset: CGFloat = 10
    public static let sideInset: CGFloat = 12

    public var leftSideInset: CGFloat {
        let reserved = ChatComponentsHooks.detachedWindowReservedWidth(view.window)
        return reserved > 0 ? reserved : Self.sideInset
    }

    public let view: LoomView
    public var popupPlacement: ChatHeaderPopupPlacement? {
        didSet { headerDocument?.popupPlacement = popupPlacement }
    }
    public private(set) var frame: NSRect
    public var barBounds: NSRect { frame.size.bounds }

    private var visibleBarBounds: NSRect {
        guard let viewport = popupPlacement?.viewport() else { return barBounds }
        return barBounds.intersection(viewport.offsetBy(dx: -frame.minX, dy: -frame.minY))
    }

    private var backingScaleFactor: CGFloat { view.backingScaleFactor }

    private var needsLayout: Bool {
        get { view.needsLayout }
        set { view.needsLayout = newValue }
    }

    private func windowChanged() {
        if headerDocument?.frame != documentFrame(for: frame.size) || lastBarLayoutScale != backingScaleFactor || lastBarLayoutLeftInset != leftSideInset {
            needsLayout = true
        }
    }

    public var hasInlinePinnedMessage = false
    public var compactTitle = false
    public var updateHeaderLayout: ((ContainedViewLayoutTransition) -> Void)?
    private var appliedPlan: ChatHeaderInlineLayout?
    private var lastBarLayoutScale: CGFloat?
    private var lastBarLayoutLeftInset: CGFloat?

    public func inlinePinnedMessageFrame(for width: CGFloat) -> NSRect? {
        hasInlinePinnedMessage ? headerPlan(for: width)?.pinned : nil
    }

    public func inlineHeaderFrame(for width: CGFloat) -> NSRect? {
        headerPlan(for: width)?.accessory
    }

    private func headerPlan(for width: CGFloat, height: CGFloat? = nil) -> ChatHeaderInlineLayout? {
        func number(_ value: CGFloat?) -> Value {
            value.map { .double(Double($0)) } ?? .null
        }
        let presentation = chatInteraction.presentation
        return headerDocument?.plan([
            "w": number(width), "h": number(height ?? frame.height), "inset": number(leftSideInset), "back": .bool(hasBackButton), "close": .bool(isCloseButton),
            "call": .bool(!callHidden), "forum": .bool(showsForumSidebarButton), "panel": .bool(hasPluginSidePanel), "info": .bool(infoHandler != nil),
            "search": .bool(!searchHidden), "actionCount": headerDocument?.clusterActions(customActionFacts(customActions))?["count"] ?? .int(0),
            "preview": .bool(chatInteraction.mode == .preview), "pinnedMode": .bool(chatInteraction.mode == .pinned),
            "botForum": .bool((presentation.mainPeer as? TelegramUser)?.botInfo?.flags.contains(.hasForum) == true),
            "thread": .bool(presentation.chatLocation.threadId != nil),
            "plugin": number(pluginHeader?.frame.width), "pin": .bool(hasInlinePinnedMessage),
            "topic": .bool(avatarHidden), "compact": .bool(compactTitle), "inline": .bool(displaysInlineHeader), "titled": .bool(measuredTitle != nil),
            "companions": .int(loomCompanions.count),
            "titleText": .string(measuredTitle ?? ""), "statusText": .string(measuredStatus),
            "leftW": number(titleLoom?.leftStatusSize?.width), "rightW": number(titleLoom?.rightStatusSize?.width),
            "lockW": number(titleLockImage?.backingSize.width), "typing": typing, "scheduled": .bool(chatInteraction.mode == .scheduled),
            "badgeCount": .int(badgeCount),
            "badgeColor": .string((currentChatTheme ?? theme).colors.redUI.loomSRGBHex),
        ])
    }

    private var titleLoom: ChatHeaderTitleLoomView?
    private var pluginHeader: NSView?
    private var pluginHeaderKnowsPeer = false
    var loomTitleView: ChatHeaderTitleLoomView? { titleLoom }
    private var measuredTitle: String?
    private var measuredStatus = ""
    private var loomState = ChatHeaderTitleParts.empty

    private var loomCompanions: [PeerId] = []

    public static var totalHeight: CGFloat {
        return bubbleHeight + topInset + bottomInset
    }

    private let chatInteraction: ChatInteraction

    private var clusterPart: ChatHeaderClusterLoomView?

    let headerDocument: ChatHeaderDocumentView?
    private var badgeCount = 0

    public var hasGlassStack: Bool {
        headerDocument != nil
    }

    private var menuAnchor: NSView {
        if let headerDocument {
            return headerDocument.anchor(for: "cluster|menu", slot: "menu") ?? headerDocument.view
        }
        return view
    }

    private var hasPluginSidePanel = false

    private func syncCluster() {
        guard let clusterPart else { return }
        let peer = peerView.flatMap { peerViewMainPeer($0) }
        let actions = customActions
        let plan = headerDocument?.clusterActions(customActionFacts(actions))
        func action(_ button: String) -> ChatCustomHeaderAction? {
            guard let index = plan?[button]?.asInt, actions.indices.contains(index) else { return nil }
            return actions[index]
        }
        let primary = action("call")
        let secondary = action("search")
        let icon = primary?.icon()
        let presentation = currentChatTheme ?? theme
        let icons = presentation.icons
        clusterPart.update([
            "icons": .record([
                "call": clusterPart.asset("call", icon ?? theme.icons[.chat_header_call], primary?.accessibilityLabel),
                "voice": clusterPart.asset("voice", theme.icons[.chat_header_voice_call], primary?.accessibilityLabel),
                "forum": clusterPart.asset("forum", forumImage),
                "panel": clusterPart.asset("panel", panelImage),
                "puzzle": clusterPart.asset("puzzle", puzzleImage),
                "search": clusterPart.asset("search", secondary?.icon() ?? icons[.chat_header_search], secondary?.accessibilityLabel),
                "menu": clusterPart.asset("menu", icons[.chat_header_actions]),
                "done": clusterPart.asset("done", icons[.chat_header_done]),
            ]),
            "orange": .string(NSColor.systemOrange.loomSRGBHex),
            "open": .bool(isForumSidebarOpen), "infoVisible": .bool(infoVisible),
            "chats": .bool(showsChats), "saved": .bool(chatInteraction.peerId == chatInteraction.interactionContext.peerId),
            "customCall": .bool(icon != nil),
            "group": .bool(peer.map { $0.isGroup || $0.isSupergroup || $0.isChannel } ?? false),
            "duration": .double(ChatHeaderPanelsHooks.shared.fieldMotionDuration),
        ])
    }

    private func performClusterAction(_ action: LoomChatHeaderAction) {
        let actions = customActions
        guard let route = headerDocument?.clusterRequest("activate", [
            "action": .string(action.rawValue), "customActions": customActionFacts(actions),
        ]) else { return }
        switch route["effect"]?.asString {
        case "custom":
            guard let index = route["index"]?.asInt, actions.indices.contains(index),
                  let anchor = route["anchor"]?.asString else { return }
            actions[index].handler(headerDocument?.anchor(for: anchor) ?? view, view.superview ?? view)
            if route["refresh"]?.isTruthy == true { syncCluster() }
        case "call":
            callHandler?()
        case "toggleForum":
            forumSidebarHandler?()
        case "search":
            searchHandler?()
        case "done":
            doneHandler?()
        case "menu":
            showClusterMenu()
        case "infoPanel": infoHandler?()
        case "sidePanel":
            if let headerDocument { ChatPluginHooks.toggleSidePanel?(chatInteraction.interactionContext, chatInteraction.peerId, headerDocument.screen, "cluster|panel") }
        default:
            break
        }
    }

    public var extendedContentHeight: CGFloat = 0 {
        didSet {
            if oldValue != extendedContentHeight {
                needsLayout = true
            }
        }
    }

    private var avatarHidden = false
    private var typing: Value = .null

    private var titleLockImage: CGImage?

    private var liveBadge: CGImage?

    private var presenceManager: PeerPresenceStatusManager?

    private var searchHidden: Bool = false
    public var displaysInlineHeader: Bool = false
    public var callHidden: Bool = true

    private var customActions: [ChatCustomHeaderAction] {
        chatInteraction.mode.customChatContents?.headerActions ?? []
    }

    private func customActionFacts(_ actions: [ChatCustomHeaderAction]) -> Value {
        .record([
            "plain": .bool(chatInteraction.hidesCustomHeaderActions),
            "flags": .list(actions.map { .bool($0.showsInPlainLayout) }),
        ])
    }
    private var showActivities: Bool { appliedPlan?.activityVisible == true }

    public var hasStories: Bool {
        if let storyState = story, !storyState.items.isEmpty {
            return true
        }
        return false
    }

    public func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        if chatInteraction.presentation.mainPeer?.largeProfileImage?.resource.id.stringRepresentation == stableId.base as? String {
            return titleLoom?.avatarImageInteractionView
        }
        return nil
    }
    public func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
    }
    public func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
    }

    private var peerView: PeerView?
    private var story: PeerExpiringStoryListContext.State?
    private var counters: ChatTitleCounters = .init()

    public var connectionStatus: ConnectionStatus = .online(proxyAddress: nil) {
        didSet {
            if connectionStatus != oldValue {
                updateStatusText(presentation: chatInteraction.presentation, connectionChanged: true)
            }
        }
    }

    public var inputActivities: (PeerId, [(Peer, PeerInputActivity)])? {
        didSet {
            let activity = inputActivities.flatMap { ChatActivityPresentation.resolve($0, includesCompactTitle: true) }
            typing = activity.map { value in
                .record(["text": .string(value.text), "compact": value.compactTitle.map(Value.string) ?? .null,
                         "fallback": .string(value.fallbackText), "kind": .int(value.animation.rawValue)])
            } ?? .null
            needsLayout = true
        }
    }

    public var hasBackButton: Bool = true {
        didSet {
            if oldValue != hasBackButton {
                needsLayout = true
            }
        }
    }

    public var isCloseButton: Bool = false {
        didSet {
            if oldValue != isCloseButton {
                needsLayout = true
            }
        }
    }

    private var backLoomView: ChatHeaderBackLoomView?

    private var forumImage: CGImage?
    private var panelImage: CGImage?
    private var puzzleImage: CGImage?
    private var showsChats = false

    public var backHandler: (() -> Void)?
    public var avatarHandler: (() -> Void)?
    public var avatarAccessibilityActionName: (() -> String?)?
    public var titleHandler: (() -> Void)?
    public var searchHandler: (() -> Void)?
    public var isForumSidebarOpen = false {
        didSet { if oldValue != isForumSidebarOpen { updateForumSidebarButtonImage() } }
    }
    public var infoHandler: (() -> Void)? { didSet { if (oldValue == nil) != (infoHandler == nil) { needsLayout = true } } }
    public var infoVisible = false { didSet { if oldValue != infoVisible { syncCluster() } } }
    public var forumSidebarHandler: (() -> Void)?
    public var showsForumSidebarButton = false {
        didSet { if oldValue != showsForumSidebarButton { needsLayout = true } }
    }
    public var callHandler: (() -> Void)?
    public var doneHandler: (() -> Void)?
    public var menuContextMenu: (() -> LoomMenuHost?)?

    private var unavailableDocumentMenuMode: MenuMode = .menu
    private var currentChatTheme: TelegramPresentationTheme?

    public enum MenuMode {
        case menu
        case done
    }

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, loomEnvironment: LoomUIEnvironment? = nil) {
        self.chatInteraction = chatInteraction
        self.frame = frameRect
        let document = ChatHeaderDocumentView(chatInteraction, environment: loomEnvironment, size: frameRect.size)
        self.headerDocument = document
        if let document {
            self.view = document.view
        } else {
            let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), frame: frameRect)
            view.passesThroughUnpainted = true
            view.backgroundToken = "clear"
            view.acceptsFocus = false
            view.usesAppKitAccessibility = true
            self.view = view
        }
        view.frame = frameRect
        view.claimsUnhandledHit = { [weak self] point in
            guard let self, let window = self.view.window as? Window else { return false }
            return window.claimWindowDragHit(for: self.view, atLocal: point, within: self.visibleBarBounds)
        }
        view.onHostLayout = { [weak self] in
            guard let self else { return }
            self.updateLayout(frame: self.frame, transition: .immediate)
        }

        if let document {
            document.onWindowChange = { [weak self] _ in self?.windowChanged() }
            document.onBarAction = { [weak self] action in
                switch action {
                case .goBack:
                    self?.backHandler?()
                case .openAvatar:
                    self?.avatarHandler?()
                case .openTitle:
                    self?.titleHandler?()
                default:
                    break
                }
            }
        }

        if let view = ChatHeaderLoomPanels.make(ChatHeaderTitleLoomView.self, chatInteraction, environment: loomEnvironment, document: document, key: "title") {
            titleLoom = view
        }

        self.presenceManager = PeerPresenceStatusManager(update: { [weak self] in
            guard let self else { return }
            self.updateStatusText(presentation: self.chatInteraction.presentation)
        })

        if let view = ChatHeaderLoomPanels.make(ChatHeaderClusterLoomView.self, chatInteraction, environment: loomEnvironment, document: document, key: "cluster") {
            view.onAction = { [weak self] action in self?.performClusterAction(action) }
            clusterPart = view
        }
        if let view = ChatHeaderLoomPanels.make(ChatHeaderBackLoomView.self, chatInteraction, environment: loomEnvironment, size: NSMakeSize(40, 40), document: document, key: "back") {
            backLoomView = view
        }
        updateLocalizationAndTheme(theme: theme)
        refreshPluginHeader()
    }

    public func refreshPluginHeader() {
        let panels = chatInteraction.mode == .history && ChatPluginHooks.hasSidePanel?(chatInteraction.interactionContext, chatInteraction.peerId) == true
        if panels != hasPluginSidePanel {
            hasPluginSidePanel = panels
            updatePanelButtonImage()
            syncCluster()
            needsLayout = true
        }
        let peer = chatInteraction.peer ?? peerView.flatMap { peerViewMainPeer($0) }
        pluginHeaderKnowsPeer = peer != nil
        let next = chatInteraction.mode == .history ? ChatPluginHooks.header?(chatInteraction.interactionContext, chatInteraction.peerId, peer)?.view : nil
        guard pluginHeader != nil || next != nil else { return }
        pluginHeader?.removeFromSuperview()
        pluginHeader = next
        if let next {
            view.addSubview(next, positioned: .above, relativeTo: nil)
        }
        needsLayout = true
    }

    public func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {
        if headerDocument == nil {
            (pluginHeader as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
        }
        self.currentChatTheme = theme

        if let backLoomView {
            backLoomView.push(.record(["icons": .record([
                "back": backLoomView.asset("back", theme.icons[.chat_header_back]),
                "close": backLoomView.asset("close", theme.icons[.chat_header_close]),
            ])]))
        }
        updatePanelButtonImage()
        updateForumSidebarButtonImage()
        if headerDocument != nil {
            titleLoom?.updateLocalizationAndTheme(theme: theme)
            backLoomView?.updateLocalizationAndTheme(theme: theme)
            clusterPart?.updateLocalizationAndTheme(theme: theme)
        }

        headerDocument?.applyPresentation(theme)

        updateStatusText(presentation: chatInteraction.presentation)
        needsLayout = true
    }

    private func updatePanelButtonImage() {
        panelImage = hasPluginSidePanel ? TelegramThemeHooks.shared.image(.iconMonoforumToggle).precomposed((currentChatTheme ?? theme).colors.text) : nil
        if hasPluginSidePanel, #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "puzzlepiece.fill", accessibilityDescription: nil) {
            puzzleImage = symbol.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 6, weight: .bold))?.precomposed(.white)
        } else {
            puzzleImage = nil
        }
    }

    private func updateForumSidebarButtonImage() {
        let image = TelegramVectorIcons.named(isForumSidebarOpen ? "Icon_MonoforumToggleFilled" : "Icon_MonoforumToggle") ?? TelegramThemeHooks.shared.image(.iconMonoforumToggle)
        forumImage = image.precomposed((currentChatTheme ?? theme).colors.text, flipHorizontal: true)
        syncCluster()
    }

    public func update(_ peerView: PeerView?, story: PeerExpiringStoryListContext.State?, counters: ChatTitleCounters, animated: Bool) {
        self.counters = counters
        self.peerView = peerView
        self.story = story
        if peerView != nil {
            updateCompanion()
        }
        liveBadge = story?.hasLiveItems == true ? generateLiveStreamBadge(fontSize: 7, outerColor: theme.colors.background) : nil
        updateStatusText(presentation: chatInteraction.presentation)
        updatePeerExtras(presentation: chatInteraction.presentation, animated: animated)
        syncCluster()
        if !pluginHeaderKnowsPeer, ChatPluginHooks.header != nil, peerView.flatMap({ peerViewMainPeer($0) }) != nil {
            refreshPluginHeader()
        }
        needsLayout = true
    }

    public func updatePresentation(_ presentation: ChatPresentationInterfaceState, force: Bool = false) {
        if force {
            updateCompanion()
        }
        showsChats = presentation.chatLocation.peerId == chatInteraction.interactionContext.peerId || presentation.isMonoforum
        updateStatusText(presentation: presentation)
        updatePeerExtras(presentation: presentation, animated: false)
        syncCluster()
        needsLayout = true
    }

    public func updateSearchButton(hidden: Bool, animated _: Bool) {
        if searchHidden != hidden {
            searchHidden = hidden
            needsLayout = true
        }
    }

    public func setMenuMode(_ mode: MenuMode) {
        let duration = ChatHeaderPanelsHooks.shared.fieldMotionDuration
        let resolvedDuration: Double
        if let headerDocument {
            guard let changed = headerDocument.clusterRequest("mode", [
                "done": .bool(mode == .done), "duration": .double(duration),
            ])?["duration"]?.asFiniteDouble else { return }
            resolvedDuration = changed
        } else {
            guard unavailableDocumentMenuMode != mode else { return }
            unavailableDocumentMenuMode = mode
            resolvedDuration = duration
        }
        let transition = ContainedViewLayoutTransition.animated(duration: resolvedDuration, curve: .easeOut)
        if let updateHeaderLayout {
            updateHeaderLayout(transition)
        } else {
            updateLayout(frame: frame, transition: transition)
        }
    }

    private func showClusterMenu() {
        let event = Platform.current.input.nativeEvent
        guard let menu = menuContextMenu?() else { return }
        if let event, event.type == .leftMouseUp || event.type == .leftMouseDown {
            LoomMenuHost.present(menu, event: event, for: menuAnchor)
        } else if let window = view.window, let anchor = headerDocument?.anchor(for: "cluster|menu") {
            let point = anchor.convert(NSMakePoint(anchor.bounds.midX, anchor.bounds.midY), to: nil)
            if let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                LoomMenuHost.present(menu, event: event, for: menuAnchor)
            }
        }
    }

    public func setAvatarBadge(_ count: Int) {
        guard badgeCount != count else { return }
        badgeCount = count
        needsLayout = true
    }

    private func updateCompanion() {
        let custom = chatInteraction.mode.customChatContents
        let peers: [Peer]
        if let peer = custom?.companionPeer {
            peers = (custom?.headerAgentPeers ?? []) + [peer]
        } else {
            peers = []
        }
        (titleLoom?.images as? ChatHeaderTitlePartsImages)?.companions.update(peers)
        let ids = peers.map(\.id)
        if ids != loomCompanions {
            loomCompanions = ids
            needsLayout = true
        }
    }

    private func updatePeerExtras(presentation: ChatPresentationInterfaceState, animated: Bool) {
        guard let peerView else {
            titleLoom?.updateStatus(nil, animated: false)
            titleLoom?.updateTopicIcon(nil, animated: animated)
            avatarHidden = false
            titleLockImage = nil
            return
        }

        let context = chatInteraction.interactionContext

        titleLockImage = peerView.peers[peerView.peerId] is TelegramSecretChat ? theme.icons[.chat_header_secret_lock] : nil
        let mainPeer = peerViewMainPeer(peerView)
        let peerPlan = headerDocument?.request("headerPeer", [
            "peer": .bool(mainPeer != nil), "custom": headerDocument?.clusterActions(customActionFacts(customActions))?["hasCustom"] ?? .bool(false),
            "history": .bool(chatInteraction.mode == .history), "report": .bool(presentation.reportMode != nil),
            "saved": .bool(chatInteraction.mode.isSavedMessagesThread), "own": .bool(context.peerId == chatInteraction.peerId),
            "group": .bool(mainPeer.map { $0.isGroup || $0.isSupergroup || $0.isChannel } ?? false),
            "participants": (presentation.groupCall?.data?.participantCount).map(Value.int) ?? .null,
            "scheduled": .bool(presentation.groupCall?.activeCall.scheduleTimestamp != nil),
            "canCall": .bool(mainPeer?.canCall == true), "monoforum": .bool(chatInteraction.isMonoforum),
        ])
        callHidden = peerPlan?["call"]?.isTruthy != true
        titleLoom?.updateStatus(peerPlan?["status"]?.isTruthy == true ? peerViewMonoforumMainPeer(peerView) ?? mainPeer : nil, animated: animated)

        let topic = isTopicMode(presentation) ? presentation.threadInfo?.info : nil
        titleLoom?.updateTopicIcon(topic?.icon, animated: animated)
        avatarHidden = topic != nil
    }

    private struct TitleStatus {
        let title: String
        let status: String
        let statusInk: String
        let presence: TelegramUserPresence?
    }

    private var modeName: String {
        switch chatInteraction.mode {
        case .history: return "history"
        case .scheduled: return "scheduled"
        case .pinned: return "pinned"
        case .preview: return "preview"
        case .customLink: return "link"
        case .customChatContents: return "custom"
        case let .thread(mode):
            guard case .thread = chatInteraction.chatLocation else { return "history" }
            switch mode {
            case .comments: return "comments"
            case .replies: return "replies"
            case .topic: return "topic"
            case .savedMessages: return "saved"
            case .saved: return "archive"
            }
        }
    }

    private var connectionName: String {
        switch connectionStatus {
        case let .connecting(proxy, _): return proxy != nil ? "connectingToProxy" : "connecting"
        case .updating: return "updating"
        case .waitingForNetwork: return "waitingNetwork"
        case .online: return ""
        }
    }

    private func computeTitleStatus(presentation: ChatPresentationInterfaceState) -> TitleStatus? {
        guard let peerView, let peer = peerViewMainPeer(peerView) else { return nil }
        let own = chatInteraction.interactionContext.peerId
        let custom = chatInteraction.mode.customChatContents
        let link = chatInteraction.mode.customChatLink
        let savedPreview = isSavedChatPreview(presentation)
        let subject = (peer as? TelegramChannel)?.isMonoForum == true ? peerViewMonoforumMainPeer(peerView) : peer
        let ignoresPresence = presentation.chatMode.isSavedMessagesThread || savedPreview || presentation.chatMode.customChatLink != nil || presentation.isMonoforum
        let presence = subject is TelegramUser && !ignoresPresence ? subject.flatMap { peerView.peerPresences[$0.id] as? TelegramUserPresence } : nil
        let facts: LoomRecord = [
            "mode": .string(modeName), "connection": .string(connectionName), "monoforum": .bool(presentation.isMonoforum),
            "topic": .bool(presentation.threadInfo != nil && isTopicMode(presentation)), "savedPreview": .bool(savedPreview),
            "own": .bool(own == peerView.peerId), "notes": .bool(presentation.chatLocation.threadId.map { PeerId($0) } == own),
            "peer": .string(peer.displayTitle), "replies": counters.replies.map { .int(Int($0)) } ?? .null,
            "chats": .int(presentation.chatLocation.threadId == nil ? presentation.monoforumTopics.count : 0),
            "pins": .int(presentation.pinnedMessageId?.totalCount ?? 0),
            "name": .string(link?.name ?? custom?.kind.text ?? presentation.threadInfo?.info.title ?? ""),
            "status": .string(link?.link ?? custom?.kind.status ?? ""), "working": .bool(custom?.isWorking == true),
            "subject": subject.map { subjectFacts($0, peerView: peerView, presence: presence) } ?? .null,
            "now": .int(Int(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)),
            "timeDifference": .int(Int(chatInteraction.interactionContext.timeDifference)),
        ]
        let plan = headerDocument?.request("headerTitle", facts)
        return TitleStatus(title: plan?["title"]?.asString ?? "", status: plan?["status"]?.asString ?? "", statusInk: plan?["ink"]?.asString ?? "secondary", presence: custom == nil ? presence : nil)
    }

    private func subjectFacts(_ peer: Peer, peerView: PeerView, presence: TelegramUserPresence?) -> Value {
        var facts: [String: Value] = ["title": .string(peer.displayTitle)]
        if let user = peer as? TelegramUser {
            facts["kind"] = .string("user")
            facts["phone"] = user.phone.map(Value.string) ?? .null
            facts["replies"] = .bool(user.id == repliesPeerId)
            facts["support"] = .bool(user.flags.contains(.isSupport))
            facts["bot"] = .bool(user.botInfo != nil)
            facts["botUsers"] = user.subscriberCount.map { .int(Int($0)) } ?? .null
            facts["presence"] = presence.map(Self.presenceFacts) ?? .null
        } else if let group = peer as? TelegramGroup {
            facts["kind"] = .string("group")
            facts["members"] = .int(group.participantCount)
            let participants = (peerView.cachedData as? CachedGroupData)?.participants?.participants ?? []
            facts["presences"] = .list(participants.compactMap { (peerView.peerPresences[$0.peerId] as? TelegramUserPresence).map(Self.presenceFacts) })
        } else if let channel = peer as? TelegramChannel {
            facts["kind"] = .string("channel")
            facts["broadcast"] = .bool(channel.isChannel)
            facts["members"] = ((peerView.cachedData as? CachedChannelData)?.participantsSummary.memberCount).map { .int(Int($0)) } ?? .null
            facts["online"] = counters.online.map { .int(Int($0)) } ?? .null
        }
        return .record(LoomRecord(facts))
    }

    private static func presenceFacts(_ presence: TelegramUserPresence) -> Value {
        switch presence.status {
        case .none: return .record(["status": .string("none")])
        case let .present(until): return .record(["status": .string("present"), "timestamp": .int(Int(until))])
        case .recently: return .record(["status": .string("recently"), "lastActivity": .int(Int(presence.lastActivity))])
        case .lastWeek: return .record(["status": .string("lastWeek")])
        case .lastMonth: return .record(["status": .string("lastMonth")])
        }
    }

    private var pillStatus: String {
        appliedPlan?.spokenActivity ?? loomState["status"]?.asString ?? ""
    }

    private func updateStatusText(presentation: ChatPresentationInterfaceState, connectionChanged: Bool = false) {
        guard let result = computeTitleStatus(presentation: presentation) else {
            if titleLoom != nil {
                measuredTitle = nil
                measuredStatus = ""
                loomState["title"] = .string("")
                loomState["status"] = .string("")
            }
            needsLayout = true
            return
        }
        guard let titleLoom else {
            needsLayout = true
            return
        }
        let previousTitle = measuredTitle
        let canUpdateStatusInPlace = connectionChanged && headerDocument != nil && !needsLayout && !compactTitle && !showActivities
            && presentation.chatMode.customChatContents == nil && appliedPlan != nil
        updateLoomStatusText(result, presentation: presentation)
        if let headerDocument, canUpdateStatusInPlace, !needsLayout, previousTitle == measuredTitle,
           let plan = headerPlan(for: frame.width), plan.hasSameFrames(as: appliedPlan) {
            loomState["activityVisible"] = .bool(showActivities)
            titleLoom.update(loomState)
            headerDocument.updatePillStatus(pillStatus)
        } else {
            needsLayout = true
        }
    }

    private func updateLoomStatusText(_ result: TitleStatus, presentation: ChatPresentationInterfaceState) {
        let title = result.title
        measuredTitle = title
        loomState["title"] = .string(title)
        loomState["status"] = .string(result.status)
        let working = presentation.chatMode.customChatContents?.isWorking == true
        headerDocument?.setStatusDots(working)
        loomState["shimmer"] = .bool(working)
        loomState["statusColor"] = .string(result.statusInk)
        measuredStatus = result.status.isEmpty ? "" : result.status + (working ? "..." : "")

        if let presence = result.presence {
            self.presenceManager?.reset(presence: presence, timeDifference: Int32(chatInteraction.interactionContext.timeDifference))
        }
    }

    private func isSavedChatPreview(_ presentation: ChatPresentationInterfaceState) -> Bool {
        return chatInteraction.mode == .preview && presentation.chatLocation.threadId != nil && presentation.chatLocation.peerId == chatInteraction.interactionContext.peerId
    }

    private func isTopicMode(_ presentation: ChatPresentationInterfaceState) -> Bool {
        return presentation.isTopicMode || (chatInteraction.mode == .preview && presentation.chatLocation.threadId != nil && !presentation.isMonoforum && !isSavedChatPreview(presentation))
    }

    private func invalidateHostLayout() {
        (view.nextResponder as? NSView ?? view.superview)?.needsLayout = true
    }

    public func batchHeaderDocument(_ body: () -> Void) {
        if let headerDocument {
            headerDocument.batch(body)
        } else {
            body()
        }
    }

    public func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        self.frame = frame
        guard headerDocument != nil else {
            if popupPlacement != nil { view.hitTestRegions = [visibleBarBounds] }
            transition.updateFrame(view: view, frame: frame)
            return
        }
        batchHeaderDocument {
            applyLayout(size: frame.size, transition: transition)
        }
    }

    private func documentFrame(for size: NSSize) -> NSRect {
        NSRect(origin: frame.origin, size: NSSize(width: size.width, height: size.height + extendedContentHeight))
    }

    private func applyLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        lastBarLayoutScale = backingScaleFactor
        lastBarLayoutLeftInset = leftSideInset
        guard let headerDocument, let plan = headerPlan(for: size.width, height: size.height) else { return }
        if !plan.hasSameFrames(as: appliedPlan) {
            invalidateHostLayout()
        }
        appliedPlan = plan
        if let pluginHeader {
            pluginHeader.isHidden = plan.plugin == nil
            if let frame = plan.plugin {
                transition.updateFrame(view: pluginHeader, frame: frame)
            }
        }
        let targetFrame = documentFrame(for: size)
        if headerDocument.frame != targetFrame {
            headerDocument.updateFrame(targetFrame, transition: transition)
        }
        headerDocument.update(bar: plan.bar, height: targetFrame.height, pill: [
            "label": .string(measuredTitle ?? ""), "value": .string(pillStatus),
            "action": .string(avatarHandler != nil ? (avatarAccessibilityActionName?() ?? "") : ""),
        ], presentation: currentChatTheme ?? theme, transition: transition)

        guard let titleLoom else { return }
        let left = titleLoom.leftStatusSize ?? .zero, right = titleLoom.rightStatusSize ?? .zero
        let lock = titleLockImage?.backingSize ?? .zero
        let parts = titleLoom.images as? ChatHeaderTitlePartsImages
        var state = loomState.merging([
            "avatar": .double(plan.avatarShown ? plan.avatarSize : 0), "topic": .bool(avatarHidden),
            "leftW": .double(left.width), "leftH": .double(left.height), "rightW": .double(right.width), "rightH": .double(right.height),
            "lock": .string(titleLockImage.flatMap { parts?.register("lock", $0) } ?? ""), "lockW": .double(lock.width), "lockH": .double(lock.height),
            "layoutScale": .double(backingScaleFactor), "activityVisible": .bool(plan.activityVisible), "act": plan.activity,
            "companions": .list(plan.avatarShown ? loomCompanions.map { .string(String($0.toInt64())) } : [])
        ])
        let avatarSource = ChatHeaderTitleLoomView.avatarSource(chatInteraction, peerView: peerView)
        titleLoom.fillParts(&state, ChatHeaderTitlePartsInput(avatar: avatarSource, avatarHidden: avatarHidden || !plan.avatarShown, avatarSize: plan.avatarSize, hasCompanions: !loomCompanions.isEmpty, story: story, live: liveBadge, topicFile: avatarHidden ? ChatHeaderTitleLoomView.topicFile(chatInteraction.presentation) : nil))
        loomState = state
        titleLoom.update(state)
    }
}
