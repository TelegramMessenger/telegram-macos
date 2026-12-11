import Cocoa
import LoomTelegram
import LoomUI
import TGUIKit
import Postbox
import TelegramCore
import TelegramMedia
import SwiftSignalKit
import AVFoundation
import AvatarUI
import Localization
import PremiumStatusViews
import ShortPeerRow
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import ChatModeTypes
import PeerPresenceRefresh
import InputDataUI
import InlineStickers


final class ChatHeaderBubblesView: View, InteractionContentViewProtocol {

    static let bubbleHeight: CGFloat = 40
    static let topInset: CGFloat = 12
    static let bottomInset: CGFloat = 10
    static let sideInset: CGFloat = 12
    static let interBubbleSpacing: CGFloat = 10

    private static let menuModeTransition: ContainedViewLayoutTransition = .animated(duration: ChatInputSendModel.fieldMotionDuration, curve: .easeOut)

    var leftSideInset: CGFloat {
        let reserved = ChatComponentsHooks.detachedWindowReservedWidth(window)
        return reserved > 0 ? reserved : Self.sideInset
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if headerDocument?.frame != documentFrame(for: frame.size) || lastBarLayoutScale != backingScaleFactor || lastBarLayoutLeftInset != leftSideInset {
            needsLayout = true
        }
    }

    var hasInlinePinnedMessage = false
    var compactTitle = false
    var updateHeaderLayout: ((ContainedViewLayoutTransition) -> Void)?
    private var previousInlineFrames = ChatHeaderInlineLayout.Frames()
    private var lastBarLayoutScale: CGFloat?
    private var lastBarLayoutLeftInset: CGFloat?

    func inlinePinnedMessageFrame(for width: CGFloat) -> NSRect? {
        guard hasInlinePinnedMessage else { return nil }
        let left = leftSideInset + (hasBackButton ? Self.bubbleHeight + Self.interBubbleSpacing : 0)
        let right = width - Self.sideInset - ChatHeaderBubblesView.clusterWidth(buttonSize: Self.bubbleHeight, count: layoutClusterCount) - Self.interBubbleSpacing - pluginHeaderReserve(for: width)
        let available = NSRect(x: left, y: Self.topInset, width: max(0, right - left), height: Self.bubbleHeight)
        return ChatHeaderInlineLayout.pinnedFrame(in: available, preferredTitleWidth: hasTitleText ? centerContentWidth() : nil, spacing: Self.interBubbleSpacing)
    }

    private func pluginHeaderReserve(for width: CGFloat) -> CGFloat {
        guard let pluginHeader, menuMode != .done else { return 0 }
        let spacing = Self.interBubbleSpacing
        let left = leftSideInset + (hasBackButton ? Self.bubbleHeight + spacing : 0)
        let clusterCount = clusterVisibleCount
        let right = width - Self.sideInset - Self.clusterWidth(buttonSize: Self.bubbleHeight, count: clusterCount) - (clusterCount > 0 ? spacing : 0)
        return ChatHeaderInlineLayout.pluginButtonReserve(buttonWidth: pluginHeader.frame.width, available: right - left, spacing: spacing)
    }

    static func clusterWidth(buttonSize: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * buttonSize + (count > 1 ? 8 : 0)
    }

    private static let centerContentPadding: CGFloat = 4
    private static let avatarTextSpacing: CGFloat = 8
    private static let textRightPadding: CGFloat = 14
    private static let minimumSecondLineWidth: CGFloat = 160

    private var titleLoom: ChatHeaderTitleLoomView?
    private var pluginHeader: NSView?
    private var pluginHeaderKnowsPeer = false
    var loomTitleView: ChatHeaderTitleLoomView? { titleLoom }
    private let titleMeasure = ChatHeaderTitleMeasure()
    private let statusMeasure = ChatHeaderTitleMeasure()
    private var loomState = ChatHeaderTitleLoomState()

    private var titleNaturalWidth: CGFloat {
        titleLoom != nil ? titleMeasure.width : 0
    }

    private var statusNaturalWidth: CGFloat {
        titleLoom != nil && shownStatus?.isEmpty == false ? statusMeasure.width : 0
    }

    private var hasTitleText: Bool {
        titleLoom != nil ? titleMeasure.hasString : false
    }

    private var hasStatusText: Bool {
        titleLoom != nil ? shownStatus?.isEmpty == false : false
    }

    private var avatarParent: NSView {
        if let titleLoom {
            return titleLoom.avatarSlot
        }
        return self
    }

    private var centerAvatarSize: CGFloat {
        return max(32, hostedAvatar?.frame.width ?? 0)
    }

    private static let companionOffset: CGFloat = ChatHeaderTitleLoomView.companionOffset
    private var companionAvatar: AvatarControl?
    private var agentAvatars: [AvatarControl] = []
    private var loomPieces = false
    private var loomCompanions: [PeerId] = []

    private var companionWidth: CGFloat {
        if loomPieces {
            return Self.companionOffset * CGFloat(loomCompanions.count)
        }
        return companionAvatar != nil ? Self.companionOffset * CGFloat(1 + agentAvatars.count) : 0
    }

    private func centerContentWidth(activityWidth: CGFloat = 0) -> CGFloat {
        let leftStatusInset: CGFloat = (leftStatusControl?.frame.width ?? 0) + (leftStatusControl != nil ? 4 : 0)
        let titleImageInset: CGFloat = titleImageView != nil ? ((titleImageView?.image?.backingSize.width ?? 0) + 4) : 0
        let statusControlWidth = (statusControl?.frame.width ?? 0) + (statusControl != nil ? 4 : 0)
        let titleLineWidth = leftStatusInset + titleImageInset + titleNaturalWidth + statusControlWidth
        let textWidth = max(titleLineWidth, statusNaturalWidth, activityWidth, Self.minimumSecondLineWidth)
        return ceil(Self.centerContentPadding + centerAvatarSize + companionWidth + Self.avatarTextSpacing + textWidth + Self.textRightPadding)
    }

    static var totalHeight: CGFloat {
        return bubbleHeight + topInset + bottomInset
    }


    private let chatInteraction: ChatInteraction

    private let barModel = ChatHeaderBarModel()
    private var clusterPart: ChatHeaderClusterLoomView?

    let headerDocument: ChatHeaderDocumentView?
    private var badgeText: (text: String, width: CGFloat)?

    var hasGlassStack: Bool {
        headerDocument != nil
    }

    private var menuAnchor: NSView {
        if let headerDocument {
            return headerDocument.anchor(for: "cluster|menu", slot: "menu") ?? headerDocument
        }
        return self
    }

    private var hasPluginSidePanel = false

    private func pluginBadged(_ image: CGImage) -> CGImage {
        let size = image.backingSize
        let diameter: CGFloat = 10
        let badge = CGRect(x: size.width - diameter, y: size.height - diameter, width: diameter, height: diameter)
        let composed = generateImage(size, contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.draw(image, in: CGRect(origin: .zero, size: size))
            context.setBlendMode(.clear)
            context.fillEllipse(in: badge.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.setFillColor(NSColor.systemOrange.cgColor)
            context.fillEllipse(in: badge)
            if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "puzzlepiece.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 6, weight: .bold)) {
                let glyph = symbol.precomposed(.white)
                let glyphSize = glyph.backingSize
                let scale = min(1, (diameter - 3) / max(glyphSize.width, glyphSize.height, 1))
                let width = glyphSize.width * scale
                let height = glyphSize.height * scale
                context.draw(glyph, in: CGRect(x: badge.midX - width / 2, y: badge.midY - height / 2, width: width, height: height))
            }
        })
        return composed ?? image
    }

    private func setCluster(_ button: ChatHeaderBarModel.Button, image: CGImage) {
        barModel.update(button) { $0.image = image }
    }

    private func setCluster(_ button: ChatHeaderBarModel.Button, hidden: Bool) {
        barModel.update(button) { $0.hidden = hidden }
    }

    private func setCluster(_ button: ChatHeaderBarModel.Button, label: String) {
        barModel.update(button) { $0.label = label }
    }

    private func setCluster(_ button: ChatHeaderBarModel.Button, value: String) {
        barModel.update(button) { $0.value = value }
    }

    private var clusterVisibleCount: Int {
        barModel.visibleCount
    }

    private var layoutClusterCount: Int {
        guard menuMode == .done else { return clusterVisibleCount }
        return (callHidden ? 0 : 1) + (showsForumSidebarButton ? 1 : 0) + (searchHidden && customActions.count < 2 ? 0 : 1)
            + (chatInteraction.mode == .preview || hidesForumMenuButton ? 0 : 1)
    }

    private func clusterLabel(_ button: ChatHeaderBarModel.Button) -> String {
        switch button {
        case .call:
            return callAccessibilityLabel()
        case .menu:
            return menuAccessibilityLabel()
        default:
            return barModel.state(button).label
        }
    }

    private func syncCluster() {
        let buttons = barModel.visible.map { button in
            ChatHeaderClusterButton(id: button.rawValue, image: barModel.state(button).image, label: clusterLabel(button), value: barModel.state(button).value)
        }
        clusterPart?.update(buttons: buttons, done: barModel.done, duration: barModel.doneDuration)
    }

    private func callAccessibilityLabel() -> String {
        if let action = customActions.first {
            return action.accessibilityLabel
        }
        if let peer = peerView.flatMap({ peerViewMainPeer($0) }), peer.isGroup || peer.isSupergroup || peer.isChannel {
            return L.peerInfo.actionVoiceChat
        }
        return L.voiceOver.commonCall
    }

    private func menuAccessibilityLabel() -> String {
        menuMode == .done ? L.voiceOver.commonDone : L.voiceOver.commonMore
    }

    private func performCall() {
        if let action = customActions.first {
            action.handler(headerDocument?.anchor(for: "cluster|call") ?? self, superview ?? self)
            applyCallButtonImage()
        } else {
            callHandler?()
        }
    }

    private func performSearch() {
        if customActions.count > 1 {
            customActions[1].handler(headerDocument?.anchor(for: "cluster|search") ?? self, superview ?? self)
        } else {
            searchHandler?()
        }
    }

    private func performClusterAction(_ action: LoomChatHeaderAction) {
        switch action {
        case .call:
            performCall()
        case .toggleForum:
            forumSidebarHandler?()
        case .search:
            performSearch()
        case .clusterMenu:
            handleLoomMenuClick()
        case .sidePanel:
            ChatPluginHooks.toggleSidePanel?(chatInteraction.interactionContext, chatInteraction.peerId, headerDocument?.anchor(for: "cluster|panel") ?? self)
        default:
            break
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let headerDocument else { return }
        if let superview {
            if headerDocument.superview !== superview {
                superview.addSubview(headerDocument, positioned: .above, relativeTo: self)
            }
        } else {
            headerDocument.removeFromSuperview()
        }
    }

    override func accessibilityChildren() -> [Any]? {
        if headerDocument != nil {
            return []
        }
        return super.accessibilityChildren()
    }


    /// Extra vertical height the container should cover beyond
    /// `bubbleBarHeight`. Used to extend the merged glass region down to
    /// cover the chat-header (pinned messages etc.) area.
    public var extendedContentHeight: CGFloat = 0 {
        didSet {
            if oldValue != extendedContentHeight {
                needsLayout = true
            }
        }
    }


    private var hostedAvatar: AvatarStoryControl?
    private var avatarHidden = false {
        didSet { hostedAvatar?.isHidden = avatarHidden }
    }

    private var avatarControl: AvatarStoryControl {
        if let hostedAvatar { return hostedAvatar }
        let avatar = AvatarStoryControl(font: .avatar(12), size: NSMakeSize(32, 32))
        avatar.userInteractionEnabled = false
        avatar.isHidden = avatarHidden
        hostedAvatar = avatar
        titleLoom?.avatarSlot.addSubview(avatar)
        return avatar
    }
    private var statusHidden = false
    private var shownStatus: String?
    private var statusScramble: (ticker: ChatDictationRevealTicker, target: String, start: CFTimeInterval)?
    private var statusAttributes: [NSAttributedString.Key: Any] = [:]
    private var statusDotsTimer: Foundation.Timer?
    private var statusDotsPhase = 1
    private let activities = ChatActivitiesModel(fitsAvailableWidth: true)

    private var titleImageView: ImageView?

    private var statusControl: PremiumStatusControl?
    private var leftStatusControl: PremiumStatusControl?
    private var liveStreamView: ImageView?
    private var inlineTopicPhotoLayer: InlineStickerItemLayer?

    private var presenceManager: PeerPresenceStatusManager?

    private var searchHidden: Bool = false
    var displaysInlineHeader: Bool = false
    var callHidden: Bool = true

    private var customActions: [ChatCustomHeaderAction] {
        let actions = chatInteraction.mode.customChatContents?.headerActions ?? []
        return chatInteraction.hidesCustomHeaderActions ? actions.filter(\.showsInPlainLayout) : actions
    }
    private var showActivities: Bool = false
    private var shownTitle: String?
    private var titleScramble: (ticker: ChatDictationRevealTicker, target: String, start: CFTimeInterval)?

    var avatarStoryControl: AvatarStoryControl {
        return avatarControl
    }

    var hasStories: Bool {
        if let storyState = story, !storyState.items.isEmpty {
            return true
        }
        return false
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        if chatInteraction.presentation.mainPeer?.largeProfileImage?.resource.id.stringRepresentation == stableId.base as? String {
            return titleLoom?.avatarImageInteractionView ?? avatarControl.avatar
        }
        return nil
    }
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
    }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
    }
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        return nil
    }
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
    }

    private var peerView: PeerView?
    private var story: PeerExpiringStoryListContext.State?
    private var counters: ChatTitleCounters = .init()

    var connectionStatus: ConnectionStatus = .online(proxyAddress: nil) {
        didSet {
            if connectionStatus != oldValue {
                updateStatusText(presentation: chatInteraction.presentation, connectionChanged: true)
            }
        }
    }

    var inputActivities: (PeerId, [(Peer, PeerInputActivity)])? {
        didSet {
            updateInputActivities(width: inputActivitiesWidth ?? 0)
        }
    }

    private var inputActivitiesWidth: CGFloat?

    private func updateInputActivities(width: CGFloat) {
        if let inputActivities, self.chatInteraction.mode != .scheduled && self.chatInteraction.mode != .pinned {
            inputActivitiesWidth = width
            let textColor = theme.colors.accent
            activities.update(with: inputActivities, for: width, theme: theme.activity(key: 4, foregroundColor: textColor, backgroundColor: .clear), layout: { [weak self] show in
                guard let self else { return }
                self.showActivities = show
                if let view = self.activities.view {
                    view.layer?.opacity = 1
                    view.layer?.removeAllAnimations()
                    self.updateActivitiesAttachment(view, show: show)
                }
                self.statusHidden = show || !self.hasStatusText
                self.needsLayout = true
            })
        } else {
            inputActivitiesWidth = nil
            activities.clean()
            showActivities = false
            if let view = self.activities.view {
                updateActivitiesAttachment(view, show: false)
            }
            self.statusHidden = !self.hasStatusText
            self.needsLayout = true
        }
    }

    private func updateActivitiesAttachment(_ view: NSView, show: Bool) {
        if show, let titleLoom {
            if view.superview !== titleLoom.activitiesSlot {
                titleLoom.activitiesSlot.addSubview(view)
            }
        } else {
            view.removeFromSuperview()
        }
    }

    var hasBackButton: Bool = true {
        didSet {
            if oldValue != hasBackButton {
                updateBackButtonIcon()
                needsLayout = true
            }
        }
    }

    var isCloseButton: Bool = false {
        didSet {
            if oldValue != isCloseButton {
                updateBackButtonIcon()
            }
        }
    }

    private var backLoomView: ChatHeaderBackLoomView?

    private func updateBackButtonIcon() {
        let icon = isCloseButton ? theme.icons.chat_header_close : theme.icons.chat_header_back
        backLoomView?.update(icon: icon)
    }

    var backHandler: (() -> Void)?
    var avatarHandler: (() -> Void)?
    var avatarAccessibilityActionName: (() -> String?)?
    var titleHandler: (() -> Void)?
    var searchHandler: (() -> Void)?
    var isForumSidebarOpen = false {
        didSet {
            if oldValue != isForumSidebarOpen {
                updateForumSidebarButtonImage()
            }
        }
    }
    var forumSidebarHandler: (() -> Void)?
    var showsForumSidebarButton = false {
        didSet {
            if oldValue != showsForumSidebarButton {
                setCluster(.forum, hidden: !showsForumSidebarButton)
                needsLayout = true
            }
        }
    }
    var callHandler: (() -> Void)?
    var doneHandler: (() -> Void)?
    var menuContextMenu: (() -> ContextMenu?)?
    private var avatarBadge: View?

    private var menuMode: MenuMode = .menu

    /// Most-recent chat theme used to render this view. Stored so helpers
    /// like `applyMenuMode` — which may be called outside the scope of
    /// `updateLocalizationAndTheme` (e.g. from `setMenuMode`) — can resolve
    /// tints/icons against the chat's palette instead of falling through
    /// to the global app `theme` singleton, which is wrong for chats on a
    /// custom palette or wallpaper.
    private var currentChatTheme: TelegramPresentationTheme?

    enum MenuMode {
        case menu
        case done
    }

    init(frame frameRect: NSRect, chatInteraction: ChatInteraction, loomEnvironment: LoomUIEnvironment? = nil) {
        self.chatInteraction = chatInteraction

        let document: ChatHeaderDocumentView? = ChatHeaderLoomPanels.makeDocument(chatInteraction, environment: loomEnvironment, size: frameRect.size)
        self.headerDocument = document

        super.init(frame: frameRect)

        self.backgroundColor = .clear
        self.isEventLess = true
        self.layer?.masksToBounds = false

        if let document {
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
        setCluster(.forum, hidden: true)

        if let view = ChatHeaderLoomPanels.makeTitle(chatInteraction, environment: loomEnvironment, document: document) {
            titleLoom = view
            loomPieces = true
            if !loomDrawsAvatar {
                _ = avatarControl
            }
        } else {
            _ = avatarControl
        }
        if let activitiesView = activities.view {
            activitiesView.isEventLess = true
        }


        setCluster(.call, hidden: true)


        self.presenceManager = PeerPresenceStatusManager(update: { [weak self] in
            guard let self else { return }
            self.updateStatusText(presentation: self.chatInteraction.presentation)
        })

        updateLocalizationAndTheme(theme: theme)


        if let view = ChatHeaderLoomPanels.makeCluster(chatInteraction, environment: loomEnvironment, document: document) {
            view.onAction = { [weak self] action in self?.performClusterAction(action) }
            clusterPart = view
            syncCluster()
        }
        if let view = ChatHeaderLoomPanels.makeBack(chatInteraction, environment: loomEnvironment, document: document) {
            backLoomView = view
            updateBackButtonIcon()
        }
        refreshPluginHeader()
    }

    func refreshPluginHeader() {
        let panels = chatInteraction.mode == .history && ChatPluginHooks.hasSidePanel?(chatInteraction.interactionContext, chatInteraction.peerId) == true
        if panels != hasPluginSidePanel {
            hasPluginSidePanel = panels
            needsLayout = true
        }
        let peer = chatInteraction.peer ?? peerView.flatMap { peerViewMainPeer($0) }
        pluginHeaderKnowsPeer = peer != nil
        let next = chatInteraction.mode == .history ? ChatPluginHooks.header?(chatInteraction.interactionContext, chatInteraction.peerId, peer) : nil
        guard pluginHeader != nil || next != nil else { return }
        pluginHeader?.removeFromSuperview()
        pluginHeader = next
        if let next { (headerDocument ?? self).addSubview(next, positioned: .above, relativeTo: nil) }
        needsLayout = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        self.currentChatTheme = theme

        updateBackButtonIcon()

        let actions = customActions
        setCluster(.search, image: actions.count > 1 ? actions[1].icon() ?? theme.icons.chat_header_search : theme.icons.chat_header_search)
        setCluster(.search, label: actions.count > 1 ? actions[1].accessibilityLabel : L.voiceOver.commonSearch)

        updateForumSidebarButtonImage()
        setCluster(.panel, image: pluginBadged(TelegramThemeHooks.shared.image(.iconMonoforumToggle).precomposed(theme.colors.text)))
        setCluster(.panel, label: L.plugins.sidePanelToggle)


        applyCallButtonImage()
        if headerDocument != nil {
            titleLoom?.updateLocalizationAndTheme(theme: theme)
            backLoomView?.updateLocalizationAndTheme(theme: theme)
            clusterPart?.updateLocalizationAndTheme(theme: theme)
        }

        headerDocument?.applyPresentation(theme)
        applyMenuMode()

        updateStatusText(presentation: chatInteraction.presentation)
        needsLayout = true
    }

    private func updateForumSidebarButtonImage() {
        let palette = (currentChatTheme ?? theme).colors
        let image = ChatUIHooks.shared.forumSidebarToggleImage?(isForumSidebarOpen) ?? TelegramThemeHooks.shared.image(.iconMonoforumToggle)
        setCluster(.forum, image: image.precomposed(palette.text, flipHorizontal: true))
        setCluster(.forum, value: isForumSidebarOpen ? L.voiceOver.commonSelected : L.voiceOver.commonNotSelected)
        syncCluster()
    }

    private func applyCallButtonImage() {
        if let action = customActions.first, let icon = action.icon() {
            setCluster(.call, image: icon)
        } else if let peer = peerView.flatMap({ peerViewMainPeer($0) }), peer.isGroup || peer.isSupergroup || peer.isChannel {
            setCluster(.call, image: theme.icons.chat_header_voice_call)
        } else {
            setCluster(.call, image: theme.icons.chat_header_call)
        }
        syncCluster()
    }

    func update(_ peerView: PeerView?, story: PeerExpiringStoryListContext.State?, counters: ChatTitleCounters, animated: Bool) {
        self.counters = counters
        self.peerView = peerView
        self.story = story
        updateAvatar(animated: animated)
        updateStoryRing(story, animated: animated)
        updateLiveStream(story, animated: animated)
        updateStatusText(presentation: chatInteraction.presentation)
        updatePeerExtras(presentation: chatInteraction.presentation, animated: animated)
        applyCallButtonImage()
        if !pluginHeaderKnowsPeer, ChatPluginHooks.header != nil, peerView.flatMap({ peerViewMainPeer($0) }) != nil {
            refreshPluginHeader()
        }
        needsLayout = true
    }

    func updatePresentation(_ presentation: ChatPresentationInterfaceState, force: Bool = false) {
        if force {
            updateCompanion()
            if !loomDrawsAvatar, let avatarPeer = chatInteraction.mode.customChatContents?.avatarPeer {
                avatarControl.setPeer(account: chatInteraction.interactionContext.account, peer: avatarPeer, disableForum: true)
            }
        }
        setCluster(.forum, label: presentation.chatLocation.peerId == chatInteraction.interactionContext.peerId || presentation.isMonoforum ? localizedString("Chat.Sidebar.ShowChats") : L.chatList.topicsTag)
        updateStatusText(presentation: presentation, force: force)
        updatePeerExtras(presentation: presentation, animated: false)
        applyCallButtonImage()
        needsLayout = true
    }


    func updateSearchButton(hidden: Bool, animated: Bool) {
        if searchHidden != hidden {
            searchHidden = hidden
            setCluster(.search, hidden: hidden)
            needsLayout = true
        }
    }

    func setMenuMode(_ mode: MenuMode) {
        if menuMode != mode {
            menuMode = mode
            self.applyMenuMode(animated: true)
            if let updateHeaderLayout {
                updateHeaderLayout(Self.menuModeTransition)
            } else {
                self.updateLayout(size: self.frame.size, transition: Self.menuModeTransition)
            }
        }
    }

    private func applyMenuMode(animated: Bool = false) {
        let activeTheme = currentChatTheme ?? theme
        switch menuMode {
        case .menu:
            setCluster(.menu, image: activeTheme.icons.chat_header_actions)
        case .done:
            setCluster(.menu, image: activeTheme.icons.chat_header_done)
        }
        barModel.done = menuMode == .done
        barModel.doneDuration = Self.menuModeTransition.duration
        if headerDocument == nil {
            syncCluster()
        }
    }

    private func handleLoomMenuClick() {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown {
            switch menuMode {
            case .menu:
                guard let menu = menuContextMenu?() else { return }
                AppMenu.show(menu: menu, event: event, for: menuAnchor)
            case .done:
                doneHandler?()
            }
        } else {
            handleAccessibilityMenuPress()
        }
    }

    private func handleAccessibilityMenuPress() {
        switch menuMode {
        case .menu:
            guard let menu = menuContextMenu?(), let window = window ?? headerDocument?.window, let anchor = headerDocument?.anchor(for: "cluster|menu") else { return }
            let point = anchor.convert(NSMakePoint(anchor.bounds.midX, anchor.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            AppMenu.show(menu: menu, event: event, for: menuAnchor)
        case .done:
            doneHandler?()
        }
    }

    func setAvatarBadge(_ count: Int) {
        if headerDocument != nil {
            let text: String? = count > 0 ? (count > 99 ? "99+" : "\(count)") : nil
            guard text != badgeText?.text else { return }
            if let text {
                let layout = TextViewLayout(.initialize(string: text, color: .white, font: .medium(.small)))
                layout.measure(width: .greatestFiniteMagnitude)
                badgeText = (text, layout.layoutSize.width)
            } else {
                badgeText = nil
            }
            needsLayout = true
            return
        }
        guard count > 0 else {
            avatarBadge?.removeFromSuperview()
            avatarBadge = nil
            return
        }
        let badge: View
        if let current = avatarBadge {
            badge = current
        } else {
            badge = View()
            badge.isEventLess = true
            addSubview(badge)
            avatarBadge = badge
        }
        badge.subviews.forEach { $0.removeFromSuperview() }
        let layout = TextViewLayout(.initialize(string: count > 99 ? "99+" : "\(count)", color: .white, font: .medium(.small)))
        layout.measure(width: .greatestFiniteMagnitude)
        let text = TextView()
        text.userInteractionEnabled = false
        text.isSelectable = false
        text.update(layout)
        badge.addSubview(text)
        badge.setFrameSize(NSMakeSize(max(16, layout.layoutSize.width + 8), 16))
        badge.layer?.cornerRadius = 8
        badge.backgroundColor = (currentChatTheme ?? theme).colors.redUI
        text.center()
        needsLayout = true
    }

    private var loomDrawsAvatar: Bool {
        titleLoom != nil
    }

    private func updateAvatar(animated: Bool) {
        guard let peerView = peerView else { return }
        let context = chatInteraction.interactionContext

        updateCompanion()
        guard !loomDrawsAvatar else { return }
        if let avatarPeer = chatInteraction.mode.customChatContents?.avatarPeer {
            avatarControl.setPeer(account: context.account, peer: avatarPeer, disableForum: true)
        } else if let peer = peerViewMainPeer(peerView) {
            if peer.id == repliesPeerId {
                let icon = theme.icons.chat_replies_avatar
                avatarControl.setSignal(generateEmptyPhoto(avatarControl.frame.size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(avatarControl.frame.size.width - 14, avatarControl.frame.size.height - 14)), cornerRadius: nil), bubble: false) |> map { ($0, false) })
            } else if peer.id == context.peerId, chatInteraction.mode.isSavedMessagesThread || isSavedChatPreview(chatInteraction.presentation) {
                let icon = theme.icons.chat_my_notes
                avatarControl.setSignal(generateEmptyPhoto(avatarControl.frame.size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(avatarControl.frame.size.width - 4, avatarControl.frame.size.height - 4)), cornerRadius: nil), bubble: false) |> map { ($0, false) })
            } else if peer.id == context.peerId {
                let icon = theme.icons.searchSaved
                avatarControl.setSignal(generateEmptyPhoto(avatarControl.frame.size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(avatarControl.frame.size.width - 12, avatarControl.frame.size.height - 12)), cornerRadius: nil), bubble: false) |> map { ($0, false) })
            } else {
                if peer.isMonoForum, let mainForumPeer = peerViewMonoforumMainPeer(peerView) {
                    avatarControl.setState(account: context.account, state: .PeerAvatar(peer, TelegramUtilsHooks.shared.peerLetters(mainForumPeer), mainForumPeer.smallProfileImage, mainForumPeer.namePeerColor, nil, nil, mainForumPeer.groupAccess.canManageDirect, nil))
                } else {
                    avatarControl.setPeer(account: context.account, peer: peer, disableForum: true)
                }
            }
        }
    }

    private func updateCompanion() {
        if loomPieces {
            let peers: [Peer]
            if let peer = chatInteraction.mode.customChatContents?.companionPeer {
                peers = Array((chatInteraction.mode.customChatContents?.headerAgentPeers ?? []).prefix(3)) + [peer]
            } else {
                peers = []
            }
            setLoomCompanions(peers)
            return
        }
        guard let peer = chatInteraction.mode.customChatContents?.companionPeer else {
            if let companionAvatar {
                companionAvatar.removeFromSuperview()
                self.companionAvatar = nil
                needsLayout = true
            }
            updateAgentAvatars([])
            return
        }
        let avatar: AvatarControl
        if let current = companionAvatar {
            avatar = current
        } else {
            avatar = AvatarControl(font: .avatar(12))
            avatar.setFrameSize(NSMakeSize(32, 32))
            avatar.userInteractionEnabled = false
            avatarParent.addSubview(avatar, positioned: .above, relativeTo: avatarControl)
            companionAvatar = avatar
            needsLayout = true
        }
        avatar.setPeer(account: chatInteraction.interactionContext.account, peer: peer, disableForum: true)
        updateAgentAvatars(Array((chatInteraction.mode.customChatContents?.headerAgentPeers ?? []).prefix(3)))
    }

    private func setLoomCompanions(_ peers: [Peer]) {
        titleLoom?.updateCompanions(peers)
        let ids = peers.map(\.id)
        if ids != loomCompanions {
            loomCompanions = ids
            needsLayout = true
        }
    }

    private func updateAgentAvatars(_ peers: [Peer]) {
        while agentAvatars.count > peers.count {
            agentAvatars.removeLast().removeFromSuperview()
            needsLayout = true
        }
        while agentAvatars.count < peers.count {
            let avatar = AvatarControl(font: .avatar(12))
            avatar.setFrameSize(NSMakeSize(32, 32))
            avatar.userInteractionEnabled = false
            avatarParent.addSubview(avatar, positioned: .above, relativeTo: agentAvatars.last ?? companionAvatar ?? avatarControl)
            agentAvatars.append(avatar)
            needsLayout = true
        }
        for (avatar, peer) in zip(agentAvatars, peers) {
            avatar.setPeer(account: chatInteraction.interactionContext.account, peer: peer, disableForum: true)
        }
    }

    private func updateStoryRing(_ story: PeerExpiringStoryListContext.State?, animated: Bool) {
        guard !loomDrawsAvatar else { return }
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        if let storyState = story, !storyState.items.isEmpty {
            let component = AvatarStoryIndicatorComponent(state: storyState, presentation: theme, isRoundedRect: false)
            avatarControl.update(component: component, availableSize: NSMakeSize(26, 26), transition: transition)
        } else {
            avatarControl.update(component: nil, availableSize: NSMakeSize(32, 32), transition: transition)
        }
    }

    private func updateLiveStream(_ story: PeerExpiringStoryListContext.State?, animated: Bool) {
        if let story = story, story.hasLiveItems {
            let current: ImageView
            if let view = liveStreamView {
                current = view
            } else {
                current = ImageView()
                current.isEventLess = true
                current.isAccessibilityDecorative = true
                self.liveStreamView = current
                avatarParent.addSubview(current)
            }
            current.image = ChatUIHooks.shared.generateLiveStreamBadge(7, theme.colors.background)
            current.sizeToFit()
        } else if let view = liveStreamView {
            performSubviewRemoval(view, animated: animated)
            self.liveStreamView = nil
        }
    }

    private func updatePeerExtras(presentation: ChatPresentationInterfaceState, animated: Bool) {
        guard let peerView else {
            removePremiumControls()
            removeTopicLayer(animated: animated)
            titleImageView?.removeFromSuperview()
            titleImageView = nil
            return
        }

        let context = chatInteraction.interactionContext

        applyTitleLock(peerView.peers[peerView.peerId] is TelegramSecretChat)

        var displayPeer: Peer?
        if peerViewMainPeer(peerView) != nil, chatInteraction.mode == .history || chatInteraction.mode.isSavedMessagesThread {
            if let peer = (peerViewMonoforumMainPeer(peerView) ?? peerViewMainPeer(peerView)) {
                if chatInteraction.interactionContext.peerId != chatInteraction.peerId || chatInteraction.mode.isSavedMessagesThread, presentation.reportMode == nil {
                    displayPeer = peer
                }
            }
        }
        applyStatusControls(displayPeer, animated: animated)

        if let threadInfo = presentation.threadInfo, isTopicMode(presentation) {
            let size = NSMakeSize(30, 30)
            let info = threadInfo.info
            let fallbackFile = TelegramUtilsHooks.shared.topicFile!(info.title, info.iconColor, presentation.chatLocation.threadId == 1)
            let targetFileId: Int64 = info.icon ?? fallbackFile.fileId.id
            let current: InlineStickerItemLayer
            if let layer = self.inlineTopicPhotoLayer, layer.file?.fileId.id == targetFileId {
                current = layer
            } else {
                if let layer = inlineTopicPhotoLayer {
                    performSublayerRemoval(layer, animated: animated)
                    self.inlineTopicPhotoLayer = nil
                }
                if let fileId = info.icon {
                    current = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .playCount(2))
                } else {
                    current = .init(account: context.account, file: fallbackFile, size: size, playPolicy: .playCount(2))
                }
                let topicHost: NSView = (titleLoom?.topicSlot as NSView?) ?? self
                current.superview = topicHost
                topicHost.layer?.addSublayer(current)
                self.inlineTopicPhotoLayer = current
            }
            avatarHidden = true
        } else {
            removeTopicLayer(animated: animated)
            avatarHidden = false
        }

        var callVisible = false
        switch chatInteraction.mode {
        case .history:
            if let peer = peerViewMainPeer(peerView) {
                if peer.isGroup || peer.isSupergroup || peer.isChannel {
                    if let groupCall = presentation.groupCall {
                        if let data = groupCall.data, data.participantCount == 0 && groupCall.activeCall.scheduleTimestamp == nil {
                            callVisible = presentation.reportMode == nil
                        } else {
                            callVisible = false
                        }
                    } else {
                        callVisible = false
                    }
                } else {
                    callVisible = peer.canCall && chatInteraction.peerId != chatInteraction.interactionContext.peerId && presentation.reportMode == nil && !chatInteraction.isMonoforum
                }
            }
        default:
            callVisible = false
        }
        if !customActions.isEmpty {
            callVisible = true
        }
        callHidden = !callVisible
        setCluster(.call, hidden: !callVisible)
    }

    private func applyTitleLock(_ secret: Bool) {
        if secret {
            let current: ImageView
            if let view = titleImageView {
                current = view
            } else {
                current = ImageView()
                current.isEventLess = true
                current.isAccessibilityDecorative = true
                titleImageView = current
            }
            current.image = theme.icons.chat_header_secret_lock
            current.sizeToFit()
        } else {
            titleImageView?.removeFromSuperview()
            titleImageView = nil
        }
    }

    private func applyStatusControls(_ displayPeer: Peer?, animated: Bool) {
        let context = chatInteraction.interactionContext
        titleLoom?.statusPeer = displayPeer
        var newStatusControl: PremiumStatusControl?
        var newLeftStatusControl: PremiumStatusControl?
        if let displayPeer {
            newStatusControl = PremiumStatusControl.control(displayPeer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, cached: self.statusControl, animated: animated)
            newLeftStatusControl = PremiumStatusControl.control(displayPeer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: true, isSelected: false, cached: self.leftStatusControl, animated: animated)
        }

        if let control = newStatusControl {
            self.statusControl = control
            let target: NSView = (titleLoom?.rightSlot as NSView?) ?? self
            if control.superview !== target {
                target.addSubview(control)
            }
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        if let control = newLeftStatusControl {
            self.leftStatusControl = control
            let target: NSView = (titleLoom?.leftSlot as NSView?) ?? self
            if control.superview !== target {
                target.addSubview(control)
            }
        } else if let view = self.leftStatusControl {
            performSubviewRemoval(view, animated: animated)
            self.leftStatusControl = nil
        }
    }

    private func removePremiumControls() {
        if let view = self.statusControl {
            view.removeFromSuperview()
            self.statusControl = nil
        }
        if let view = self.leftStatusControl {
            view.removeFromSuperview()
            self.leftStatusControl = nil
        }
    }

    private func removeTopicLayer(animated: Bool) {
        if let layer = inlineTopicPhotoLayer {
            performSublayerRemoval(layer, animated: animated)
            self.inlineTopicPhotoLayer = nil
        }
    }

    private func computeTitleStatus(presentation: ChatPresentationInterfaceState) -> PeerStatusStringResult? {
        guard let peerView = peerView, let peer = peerViewMainPeer(peerView) else {
            return nil
        }

        var result = stringStatus(for: peerView, context: chatInteraction.interactionContext, theme: PeerStatusStringTheme(titleFont: .medium(.title), statusColor: theme.colors.grayText, highlightColor: theme.colors.accent), onlineMemberCount: counters.online, ignoreActivity: presentation.chatMode.isSavedMessagesThread || isSavedChatPreview(presentation) || presentation.chatMode.customChatLink != nil || presentation.isMonoforum)

        if presentation.isMonoforum {
            if !presentation.monoforumTopics.isEmpty, presentation.chatLocation.threadId == nil {
                result = result.withUpdatedStatus(L.chat.titleChats(presentation.monoforumTopics.count))
            } else {
                result = result.withUpdatedStatus(L.chat.titleTopic(Int(counters.replies ?? 0)))
            }
        } else if let customLinkContents = chatInteraction.mode.customChatLink {
            result = result.withUpdatedTitle(customLinkContents.name.isEmpty ? customLinkContents.link : customLinkContents.name).withUpdatedStatus(customLinkContents.name.isEmpty ? "" : customLinkContents.link)
        } else if let customChatContents = chatInteraction.mode.customChatContents {
            result = result.withUpdatedTitle(customChatContents.kind.text).withUpdatedStatus(customChatContents.kind.status)
            let status = result.status.mutableCopy() as! NSMutableAttributedString
            status.addAttribute(.foregroundColor, value: theme.colors.grayText, range: status.range)
            result = PeerStatusStringResult(result.title, status, presence: nil)
        } else if chatInteraction.mode == .pinned {
            result = result.withUpdatedTitle(L.chat.titlePinnedMessages(presentation.pinnedMessageId?.totalCount ?? 0)).withUpdatedStatus("")
        } else if chatInteraction.mode == .scheduled {
            result = result.withUpdatedTitle(L.chat.titleScheduledMessages).withUpdatedStatus("")
        } else if let threadInfo = presentation.threadInfo, isTopicMode(presentation) {
            if let count = counters.replies, count > 0 {
                result = result.withUpdatedTitle(threadInfo.info.title).withUpdatedStatus(L.chat.titleTopic(Int(count)))
            } else {
                result = result.withUpdatedTitle(threadInfo.info.title).withUpdatedStatus(L.peerInfo.topicStatusIn(peer.displayTitle))
            }
        } else if case let .thread(mode) = chatInteraction.mode, case let .thread(data) = chatInteraction.chatLocation {
            switch mode {
            case .comments:
                result = result.withUpdatedTitle(L.chat.titleDiscussion).withUpdatedStatus(L.chat.titleComments(Int(counters.replies ?? 0)))
            case .replies:
                result = result.withUpdatedTitle(L.chat.titleDiscussion).withUpdatedStatus(L.chat.titleReplies(Int(counters.replies ?? 0)))
            case .topic:
                if let count = counters.replies, count > 0 {
                    result = result.withUpdatedTitle(presentation.threadInfo?.info.title ?? "").withUpdatedStatus(L.chat.titleTopic(Int(count)))
                } else {
                    result = result.withUpdatedTitle(presentation.threadInfo?.info.title ?? "").withUpdatedStatus(L.peerInfo.topicStatusIn(peer.displayTitle))
                }
            case .savedMessages:
                result = savedChatTitle(result, peer: peer, threadId: data.threadId)
            case .saved:
                break
            }
        } else if isSavedChatPreview(presentation), let threadId = presentation.chatLocation.threadId {
            result = savedChatTitle(result, peer: peer, threadId: threadId)
        } else if chatInteraction.interactionContext.peerId == peerView.peerId {
            if chatInteraction.mode == .scheduled {
                result = result.withUpdatedTitle(L.chat.titleReminder).withUpdatedStatus("")
            } else {
                result = result.withUpdatedTitle(L.peer.savedMessages).withUpdatedStatus("")
            }
        }

        let connectionText: String?
        switch connectionStatus {
        case let .connecting(proxy, _):
            connectionText = (proxy != nil ? L.chat.connectingStatusConnectingToProxy : L.chat.connectingStatusConnecting).lowercased()
        case .updating:
            connectionText = L.chat.connectingStatusUpdating.lowercased()
        case .waitingForNetwork:
            connectionText = L.chat.connectingStatusWaitingNetwork.lowercased()
        case .online:
            connectionText = nil
        }
        if let connectionText {
            result = PeerStatusStringResult(result.title, .initialize(string: connectionText, color: theme.colors.grayText, font: .normal(.small)), presence: result.presence)
        }

        return result
    }

    private var pillAccessibilityValue: String {
        ChatHeaderDocumentBar.PillAccessibility.statusValue(activity: activities.fullActivityText, status: shownStatus)
    }

    private func updateStatusText(presentation: ChatPresentationInterfaceState, force: Bool = false, connectionChanged: Bool = false) {
        guard let result = computeTitleStatus(presentation: presentation) else {
            if titleLoom != nil {
                titleMeasure.update(nil)
                statusMeasure.update(nil)
                shownTitle = nil
                shownStatus = nil
                loomState.title = ""
                loomState.status = ""
            }
            needsLayout = true
            return
        }
        guard let titleLoom else {
            needsLayout = true
            return
        }
        let previousTitle = loomState.title
        let canUpdateStatusInPlace = connectionChanged && headerDocument != nil && !needsLayout && !compactTitle && !showActivities
            && presentation.chatMode.customChatContents == nil && titleLoom.frame.height == Self.bubbleHeight
        let previousHeight = canUpdateStatusInPlace ? titleMeasure.height : nil
        updateLoomStatusText(result, presentation: presentation)
        if let headerDocument, let previousHeight, !needsLayout, previousTitle == loomState.title, previousHeight == titleMeasure.height,
           ChatHeaderInlineLayout.Frames(accessory: inlineHeaderFrame(for: frame.width),
                                         pinned: inlinePinnedMessageFrame(for: frame.width)) == previousInlineFrames {
            let statusVisible = !statusHidden && hasStatusText
            if statusVisible != loomState.statusShown {
                positionTitleText(in: titleLoom.frame.height, statusVisible: statusVisible, activitiesHeight: nil, state: &loomState)
            }
            titleLoom.update(loomState)
            headerDocument.updatePillStatus(pillAccessibilityValue)
        } else {
            needsLayout = true
        }
    }

    private func updateLoomStatusText(_ result: PeerStatusStringResult, presentation: ChatPresentationInterfaceState) {
        let titleString = NSMutableAttributedString()
        titleString.append(result.title)
        titleString.addAttribute(.foregroundColor, value: theme.colors.text, range: titleString.range)
        titleString.addAttribute(.font, value: NSFont.medium(.text), range: titleString.range)
        titleMeasure.update(titleString)
        loomState.titleColor = theme.colors.text

        let title = titleString.string
        let previous = shownTitle
        shownTitle = title
        if titleScramble?.target == title {
        } else if presentation.chatMode.customChatContents != nil, let previous, previous != title, !title.isEmpty, window != nil, titleString.containsAttachments == false {
            startTitleScramble(title)
        } else {
            stopTitleScramble()
            loomState.title = title
        }

        let customContents = presentation.chatMode.customChatContents
        let working = customContents?.isWorking == true
        var statusBase = result.status.string
        if working {
            for suffix in ["…", "..."] where statusBase.hasSuffix(suffix) {
                statusBase = String(statusBase.dropLast(suffix.count))
            }
        }
        var attributes = result.status.length > 0 ? result.status.attributes(at: 0, effectiveRange: nil) : [:]
        attributes[.font] = NSFont.normal(.small)
        statusAttributes = attributes
        setStatusDots(working)
        let previousStatus = shownStatus
        shownStatus = statusBase
        loomState.shimmer = working
        loomState.statusColor = (attributes[.foregroundColor] as? NSColor) ?? theme.colors.grayText
        loomState.dots = statusDotsTimer != nil ? statusDotsPhase : 0

        if !statusBase.isEmpty {
            statusMeasure.update(composedStatus(statusBase))
            if statusScramble?.target == statusBase {
            } else if customContents != nil, let previousStatus, !previousStatus.isEmpty, previousStatus != statusBase, window != nil {
                startStatusScramble(statusBase)
            } else {
                stopStatusScramble()
                loomState.status = statusBase
            }
            statusHidden = showActivities
        } else {
            statusMeasure.update(nil)
            stopStatusScramble()
            loomState.status = ""
            statusHidden = true
        }

        if let presence = result.presence {
            self.presenceManager?.reset(presence: presence, timeDifference: Int32(chatInteraction.interactionContext.timeDifference))
        }
    }

    private static let scrambleSwap: CFTimeInterval = 0.055
    private static let scrambleStagger: CFTimeInterval = 0.03
    private static let scrambleMaxStagger: CFTimeInterval = 0.45

    static func scrambledTitle(_ target: String, elapsed: CFTimeInterval) -> (text: String, done: Bool) {
        let symbols = ChatDictationTextEffect.allSymbols
        var done = true
        let text = target.enumerated().map { index, character -> String in
            let resolveAt = ChatDictationTextEffect.scrambleDuration + min(Double(index) * scrambleStagger, scrambleMaxStagger)
            guard elapsed < resolveAt, !character.isWhitespace else {
                return String(character)
            }
            done = false
            return symbols[(index * 7 + Int(elapsed / scrambleSwap)) % symbols.count]
        }.joined()
        return (text, done)
    }

    private func startTitleScramble(_ target: String) {
        stopTitleScramble()
        let ticker = ChatDictationRevealTicker(view: self) { [weak self] in
            self?.stepTitleScramble()
        }
        titleScramble = (ticker, target, CACurrentMediaTime())
        stepTitleScramble()
    }

    deinit {
        titleScramble?.ticker.invalidate()
        statusScramble?.ticker.invalidate()
        statusDotsTimer?.invalidate()
    }

    private func startStatusScramble(_ target: String) {
        stopStatusScramble()
        let ticker = ChatDictationRevealTicker(view: self) { [weak self] in
            self?.stepStatusScramble()
        }
        statusScramble = (ticker, target, CACurrentMediaTime())
        stepStatusScramble()
    }

    private func composedStatus(_ text: String) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text, attributes: statusAttributes)
        guard statusDotsTimer != nil else {
            return string
        }
        var hidden = statusAttributes
        hidden[.foregroundColor] = NSColor.clear
        string.append(NSAttributedString(string: String(repeating: ".", count: statusDotsPhase), attributes: statusAttributes))
        string.append(NSAttributedString(string: String(repeating: ".", count: 3 - statusDotsPhase), attributes: hidden))
        return string
    }

    private func setStatusDots(_ active: Bool) {
        if active, statusDotsTimer == nil {
            statusDotsPhase = 1
            let timer = Foundation.Timer(timeInterval: 0.42, repeats: true) { [weak self] _ in
                self?.stepStatusDots()
            }
            RunLoop.main.add(timer, forMode: .common)
            statusDotsTimer = timer
        } else if !active, let timer = statusDotsTimer {
            timer.invalidate()
            statusDotsTimer = nil
        }
    }

    private func stepStatusDots() {
        statusDotsPhase = statusDotsPhase % 3 + 1
        guard let titleLoom else { return }
        loomState.dots = statusDotsPhase
        titleLoom.update(loomState)
    }

    private func stopStatusScramble() {
        statusScramble?.ticker.invalidate()
        statusScramble = nil
    }

    private func stepStatusScramble() {
        guard let scramble = statusScramble else {
            return
        }
        let frame = ChatHeaderBubblesView.scrambledTitle(scramble.target, elapsed: CACurrentMediaTime() - scramble.start)
        if let titleLoom {
            loomState.status = frame.text
            titleLoom.update(loomState)
        }
        if frame.done {
            stopStatusScramble()
        }
    }

    private func stopTitleScramble() {
        titleScramble?.ticker.invalidate()
        titleScramble = nil
    }

    private func stepTitleScramble() {
        guard let scramble = titleScramble else {
            return
        }
        let frame = ChatHeaderBubblesView.scrambledTitle(scramble.target, elapsed: CACurrentMediaTime() - scramble.start)
        if let titleLoom {
            loomState.title = frame.text
            titleLoom.update(loomState)
        }
        if frame.done {
            stopTitleScramble()
        }
    }

    private func savedChatTitle(_ result: PeerStatusStringResult, peer: Peer, threadId: Int64) -> PeerStatusStringResult {
        var result = result.withUpdatedTitle(peer.displayTitle).withUpdatedStatus("")
        if let count = counters.replies {
            result = result.withUpdatedStatus(L.sharedMedia.savedCount(Int(count)))
        }
        if PeerId(threadId) == chatInteraction.interactionContext.peerId {
            result = result.withUpdatedTitle(L.peer.myNotes)
        }
        return result
    }

    private func isSavedChatPreview(_ presentation: ChatPresentationInterfaceState) -> Bool {
        return chatInteraction.mode == .preview && presentation.chatLocation.threadId != nil && presentation.chatLocation.peerId == chatInteraction.interactionContext.peerId
    }

    private func isTopicMode(_ presentation: ChatPresentationInterfaceState) -> Bool {
        return presentation.isTopicMode || (chatInteraction.mode == .preview && presentation.chatLocation.threadId != nil && !presentation.isMonoforum && !isSavedChatPreview(presentation))
    }

    private var hidesForumMenuButton: Bool {
        guard menuMode == .menu else {
            return false
        }
        let presentation = chatInteraction.presentation
        let hasForum = (presentation.mainPeer as? TelegramUser)?.botInfo?.flags.contains(.hasForum) == true
        if let action = ChatBotForumControls.navigationAction(
            hasForum: hasForum,
            isPreview: chatInteraction.mode == .preview,
            isPinned: chatInteraction.mode == .pinned,
            historyCount: presentation.historyCount,
            threadId: presentation.chatLocation.threadId
        ) {
            return action != .more
        }
        return false
    }

    func inlineHeaderFrame(for width: CGFloat) -> NSRect? {
        let count = (callHidden ? 0 : 1)
            + (!showsForumSidebarButton ? 0 : 1)
            + (searchHidden ? 0 : 1)
            + (chatInteraction.mode == .preview || hidesForumMenuButton ? 0 : 1)
        let clusterWidth = ChatHeaderBubblesView.clusterWidth(buttonSize: Self.bubbleHeight, count: count)
        let left = leftSideInset + (hasBackButton ? Self.bubbleHeight + Self.interBubbleSpacing : 0)
        let right = width - Self.sideInset - clusterWidth - (count > 0 ? Self.interBubbleSpacing : 0) - pluginHeaderReserve(for: width)
        let available = NSMakeRect(left, Self.topInset, max(0, right - left), Self.bubbleHeight)
        if headerDocument != nil, !ChatHeaderInlineLayout.canFitAccessory(in: available, spacing: Self.interBubbleSpacing) {
            return nil
        }
        var titleWidth: CGFloat = titleLoom != nil ? titleMeasure.attributedWidth : 0
        titleWidth += statusControl?.frame.width ?? 0
        titleWidth += leftStatusControl?.frame.width ?? 0
        titleWidth += titleImageView?.image?.backingSize.width ?? 0
        let statusWidth: CGFloat = titleLoom != nil && hasStatusText ? statusMeasure.attributedWidth : 0
        let preferredWidth = max(titleWidth, statusWidth) + centerAvatarSize + 30
        return ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: preferredWidth, spacing: Self.interBubbleSpacing)
    }

    private func positionTitleText(in height: CGFloat, statusVisible: Bool, activitiesHeight: CGFloat?, state: inout ChatHeaderTitleLoomState) {
        let titleHeight = titleMeasure.height
        let secondLineHeight = activitiesHeight ?? (statusVisible ? 1 : 0)
        let scale = backingScaleFactor
        let titleY = floorToScreenPixels(scale, (height - (secondLineHeight == 0 ? titleHeight : titleHeight + 14)) / 2)
        state.titleY = titleY
        state.statusY = titleY + titleHeight + 1
        state.statusShown = statusVisible
        state.leftY = leftStatusControl.map { floorToScreenPixels(scale, titleY + (titleHeight - $0.frame.height) / 2) } ?? 0
        if let lock = state.lock {
            state.lockY = floorToScreenPixels(scale, titleY + (titleHeight - lock.backingSize.height) / 2 + 1)
        }
        state.activitiesY = titleY + titleHeight - 1
    }


    private func invalidateHostLayout() {
        if let slot = superview as? ChatScreenSlotView {
            (slot.hostView ?? slot).needsLayout = true
        } else {
            superview?.needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    func batchHeaderDocument(_ body: () -> Void) {
        if let headerDocument {
            headerDocument.batch(body)
        } else {
            body()
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        batchHeaderDocument {
            applyLayout(size: size, transition: transition)
        }
    }

    private func documentFrame(for size: NSSize) -> NSRect {
        NSRect(origin: frame.origin, size: NSSize(width: size.width, height: size.height + extendedContentHeight))
    }

    private func applyLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let bubbleHeight = Self.bubbleHeight
        let bubbleY = Self.topInset
        let spacing = Self.interBubbleSpacing
        let inlineFrame = inlineHeaderFrame(for: size.width)
        if previousInlineFrames.accessory != inlineFrame {
            previousInlineFrames.accessory = inlineFrame
            invalidateHostLayout()
        }

        let totalHeight = size.height + extendedContentHeight

        var leftX: CGFloat = leftSideInset
        if headerDocument != nil {
            lastBarLayoutScale = backingScaleFactor
            lastBarLayoutLeftInset = leftX
        }
        var stackBack: NSRect?
        if hasBackButton {
            let backFrame = NSRect(x: leftX, y: bubbleY, width: bubbleHeight, height: bubbleHeight)
            stackBack = backFrame
            leftX += bubbleHeight + spacing
        }

        let inDoneMode = (menuMode == .done)
        setCluster(.call, hidden: callHidden || inDoneMode)
        setCluster(.forum, hidden: !showsForumSidebarButton || inDoneMode)
        setCluster(.panel, hidden: !hasPluginSidePanel || inDoneMode)
        setCluster(.search, hidden: (searchHidden && customActions.count < 2) || inDoneMode)
        setCluster(.menu, hidden: chatInteraction.mode == .preview || hidesForumMenuButton)
        syncCluster()

        let clusterCount = clusterVisibleCount
        let clusterWidth = ChatHeaderBubblesView.clusterWidth(buttonSize: bubbleHeight, count: clusterCount)
        let clusterX = size.width - Self.sideInset - clusterWidth
        let clusterFrame = NSRect(x: clusterX, y: bubbleY, width: clusterWidth, height: bubbleHeight)
        var rightX: CGFloat = clusterX - (clusterCount > 0 ? spacing : 0)
        var pluginFrame: NSRect?
        if let pluginHeader {
            let width = pluginHeader.frame.width
            let fits = pluginHeaderReserve(for: size.width) > 0
            pluginHeader.isHidden = !fits
            if fits {
                let frame = NSRect(x: rightX - width, y: bubbleY, width: width, height: bubbleHeight)
                transition.updateFrame(view: pluginHeader, frame: frame)
                pluginFrame = frame
                rightX -= width + spacing
            }
        }

        let inlinePinnedFrame = inlinePinnedMessageFrame(for: size.width)
        if previousInlineFrames.pinned != inlinePinnedFrame {
            previousInlineFrames.pinned = inlinePinnedFrame
            invalidateHostLayout()
        }
        let centerAvailableMinX = leftX
        let centerAvailableMaxX = inlinePinnedFrame.map { $0.minX - spacing } ?? rightX
        let maxCenterWidth = max(0, centerAvailableMaxX - centerAvailableMinX)
        let centerWidth = compactTitle && inlinePinnedFrame == nil && hasTitleText ? min(maxCenterWidth, centerContentWidth(activityWidth: activities.preferredWidth)) : maxCenterWidth

        let avatarSize: CGFloat = centerAvatarSize
        let horizontalContentPadding: CGFloat = Self.centerContentPadding
        let avatarTextSpacing: CGFloat = Self.avatarTextSpacing
        let textRightPadding: CGFloat = Self.textRightPadding

        var centerRect = NSRect(x: centerAvailableMinX, y: bubbleY, width: centerWidth, height: bubbleHeight)
        if displaysInlineHeader, let inlineFrame {
            centerRect.size.width = inlineFrame.minX - spacing - centerRect.minX
        }
        let centerContentBounds = NSRect(origin: .zero, size: centerRect.size)

        let avatarOriginX = horizontalContentPadding
        let avatarOriginY = (centerContentBounds.height - avatarSize) / 2
        let avatarRect = NSRect(x: avatarOriginX, y: avatarOriginY, width: avatarSize, height: avatarSize)
        let avatarLocal = titleLoom != nil ? NSRect(origin: .zero, size: avatarRect.size) : avatarRect
        if !loomDrawsAvatar {
            transition.updateFrame(view: avatarControl, frame: avatarLocal)
        }
        if let avatarBadge {
            transition.updateFrame(view: avatarBadge, frame: NSRect(origin: NSMakePoint(centerRect.minX + avatarRect.minX - 4, centerRect.minY + avatarRect.minY - 5), size: avatarBadge.frame.size))
        }
        if let headerDocument {
            let targetFrame = documentFrame(for: size)
            if superview != nil, headerDocument.frame != targetFrame {
                transition.updateFrame(view: headerDocument, frame: targetFrame)
            }
            let activeTheme = currentChatTheme ?? theme
            var bar = ChatHeaderDocumentBar()
            bar.height = totalHeight
            bar.back = stackBack
            bar.backLabel = isCloseButton ? L.voiceOver.commonClose : L.voiceOver.commonBack
            bar.edge = hasBackButton ? nil : NSRect(x: 0, y: bubbleY, width: leftSideInset, height: bubbleHeight)
            bar.pill = centerRect.width > 0 ? centerRect : nil
            bar.avatar = avatarRect
            bar.pillAccessibility = .init(
                label: titleMeasure.string?.string ?? "",
                value: pillAccessibilityValue,
                action: avatarHandler != nil ? (avatarAccessibilityActionName?() ?? "") : ""
            )
            bar.cluster = clusterCount > 0 ? clusterFrame : nil
            bar.plugin = pluginFrame
            if let badgeText {
                bar.badge = ChatHeaderDocumentBadge(text: badgeText.text, frame: ChatHeaderDocumentLayout.badgeFrame(pill: centerRect, avatar: avatarRect, textWidth: badgeText.width), color: activeTheme.colors.redUI.loomSRGBHex)
            }
            headerDocument.update(bar: bar, presentation: activeTheme, transition: transition)
        }
        if let companionAvatar {
            var previous: NSView = avatarControl
            var previousRect = avatarLocal
            for (index, view) in (agentAvatars + [companionAvatar]).enumerated() {
                let rect = previousRect.offsetBy(dx: Self.companionOffset, dy: 0)
                transition.updateFrame(view: view, frame: rect)
                view.wantsLayer = true
                view.layer?.zPosition = CGFloat(index + 1)
                previous.wantsLayer = true
                previous.layer?.mask = CompanionMask.make(size: previousRect.size, hole: rect.offsetBy(dx: -previousRect.minX, dy: -previousRect.minY).insetBy(dx: -2, dy: -2))
                previous = view
                previousRect = rect
            }
            previous.layer?.mask = nil
        } else if loomPieces, !loomCompanions.isEmpty, !loomDrawsAvatar {
            let next = avatarLocal.offsetBy(dx: Self.companionOffset, dy: 0)
            avatarControl.wantsLayer = true
            avatarControl.layer?.mask = CompanionMask.make(size: avatarLocal.size, hole: next.offsetBy(dx: -avatarLocal.minX, dy: -avatarLocal.minY).insetBy(dx: -2, dy: -2))
        } else {
            hostedAvatar?.layer?.mask = nil
        }

        if let liveStreamView {
            liveStreamView.setFrameOrigin(NSMakePoint(avatarLocal.minX + (avatarSize - liveStreamView.frame.width) / 2, avatarLocal.maxY - liveStreamView.frame.height))
        }

        let statusControlWidth = (statusControl?.frame.width ?? 0) + (statusControl != nil ? 4 : 0)

        if let layer = inlineTopicPhotoLayer {
            let size: NSSize = NSMakeSize(30, 30)
            if titleLoom != nil {
                layer.frame = NSRect(origin: .zero, size: size)
            } else {
                layer.frame = NSRect(x: avatarOriginX + 1, y: floorToScreenPixels(backingScaleFactor, (centerContentBounds.height - size.height) / 2), width: size.width, height: size.height)
            }
        }

        let baseTextOriginX = avatarOriginX + avatarSize + companionWidth + avatarTextSpacing
        var titleOriginX = baseTextOriginX

        let leftStatusInset: CGFloat = (leftStatusControl?.frame.width ?? 0) + (leftStatusControl != nil ? 4 : 0)
        let titleImageInset: CGFloat = titleImageView != nil ? ((titleImageView?.image?.backingSize.width ?? 0) + 4) : 0
        titleOriginX += leftStatusInset + titleImageInset

        let statusWidthAvailable = max(0, centerContentBounds.width - baseTextOriginX - textRightPadding)
        if let inputActivitiesWidth, inputActivitiesWidth != statusWidthAvailable {
            updateInputActivities(width: statusWidthAvailable)
        }

        guard let titleLoom else { return }
        transition.updateFrame(view: titleLoom, frame: centerContentBounds)
        let statusVisible = !showActivities && !statusHidden && hasStatusText
        let activitiesView = showActivities ? activities.view : nil
        var state = loomState
        state.baseX = baseTextOriginX
        state.titleX = titleOriginX
        state.avatar = avatarSize
        state.avatarX = avatarOriginX
        state.topic = inlineTopicPhotoLayer != nil
        state.left = leftStatusControl?.frame.size ?? .zero
        state.lock = titleImageView?.image
        if let lock = state.lock {
            state.lockX = titleOriginX - lock.backingSize.width - 4
        }
        positionTitleText(in: centerContentBounds.height, statusVisible: statusVisible, activitiesHeight: activitiesView?.frame.height, state: &state)
        state.right = statusControl?.frame.size ?? .zero
        state.rightInset = statusControlWidth
        if let activitiesView {
            activitiesView.setFrameOrigin(.zero)
            state.activities = activitiesView.frame.size
        } else {
            state.activities = .zero
        }
        state.companions = loomPieces ? loomCompanions : []
        statusControl?.setFrameOrigin(.zero)
        leftStatusControl?.setFrameOrigin(.zero)
        let avatarSource = ChatHeaderTitleLoomView.avatarSource(chatInteraction, peerView: peerView)
        titleLoom.fillParts(&state, ChatHeaderTitlePartsInput(activity: activitiesView != nil ? activities : nil, avatar: avatarSource, avatarHidden: avatarHidden, avatarSize: avatarSize, hasCompanions: loomPieces && !loomCompanions.isEmpty, story: story, live: liveStreamView?.image, topicFile: inlineTopicPhotoLayer != nil ? ChatHeaderTitleLoomView.topicFile(chatInteraction.presentation) : nil, statusPeer: statusControl != nil ? titleLoom.statusPeer : nil, statusSize: statusControl?.frame.size ?? .zero))
        if !titleLoom.drawsAvatar {
            _ = avatarControl
        }
        loomState = state
        titleLoom.update(state)
    }
}

private enum CompanionMask {
    static func make(size: NSSize, hole: NSRect) -> CAShapeLayer {
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: size))
        path.addEllipse(in: hole)
        let mask = CAShapeLayer()
        mask.frame = CGRect(origin: .zero, size: size)
        mask.fillRule = .evenOdd
        mask.path = path
        return mask
    }
}
