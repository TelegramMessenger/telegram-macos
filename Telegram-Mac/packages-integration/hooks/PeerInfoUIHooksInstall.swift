import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import AlertsUI
import AppAnalytics
import AudioPlayerUI
import AudioPlayerCore
import AvatarEditorUI
import BoostUI
import CallsUI
import CaptureExclusion
import ChannelAdminUI
import ChannelSettingsUI
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import CommunityUI
import TelegramComponents
import DiceCache
import EntertainmentUI
import FilePanels
import FoundationUtils
import GalleryUI
import GroupCallScreenUI
import HostedRows
import HTMLBubbles
import ImageCanvasUI
import InAppSettings
import InputDataUI
import InviteLinksUI
import Localization
import LockdownMode
import MessageTextUtils
import MessageUtils
import PeerInfoUI
import PeerMediaUI
import PremiumUI
import PreviewSenderUI
import Reactions
import ReportUI
import SceneEffects
import SelectPeersUI
import ShareUI
import StarsUI
import StoriesUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import Translate
import UniqueGiftBackground
import WebAppUI
import WidgetSandbox

extension PremiumConfiguration: PeerInfoPremiumConfiguration {

}

private final class PeerInfoBotProfileWidgetRowItem: HostedRowItem, HTMLTwidgetRow, PeerInfoBotProfileWidgetRow {
    private let _stableId: AnyHashable
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let context: any AccountContextProtocol
    let peer: TelegramUser
    private let linkHandler: BotProfileWidgetLinkHandler
    private(set) var renderWidth: CGFloat = 0
    private let contentHeight: BotProfileWidgetHeight
    private var viewportHeight: CGFloat?

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
        self._stableId = stableId
        self.context = context
        self.peer = peer
        self.linkHandler = BotProfileWidgetLinkHandler(context: context, peer: peer, openPeer: openPeer)
        let walletReady: Bool
        if #available(macOS 10.15, *), let accountContext = context as? AccountContext {
            walletReady = widgetWalletAvailable(accountContext)
        } else {
            walletReady = false
        }
        let widgetContext = HTMLWidgetContext(botProfilePeerId: peer.id, accountPeerId: context.peerId, basePath: context.account.basePath, locale: appCurrentLanguage.languageCode, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium, walletAvailable: walletReady)
        let state = HTMLWidgetStore.shared.profileState(widget: widget, context: widgetContext, viewportHeight: BotProfileWidgetPolicy.viewportHeight(profileHeight: initialSize.height), safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea(top: BotProfileWidgetPolicy.contentSafeAreaTop))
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
        super.init(initialSize)
        _ = self.makeSize(initialSize.width)
        installHandlers()
        HTMLWidgetPublicData.shared.attachProfile(state: state, account: context.account, peers: context.engine.peers, botId: peer.id)
    }

    override var stableId: AnyHashable {
        return _stableId
    }

    override var canBeAnchor: Bool {
        return false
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
        return PeerInfoBotProfileWidgetRowView.self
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
        state.configureProfilePage(viewportHeight: height, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea(top: BotProfileWidgetPolicy.contentSafeAreaTop))
        contentDidChange()
    }

    func contentDidChange() {
        contentHeight.contentDidChange()
    }

    private func isWalletAvailable() -> Bool {
        guard #available(macOS 10.15, *), let accountContext = context as? AccountContext else {
            return false
        }
        return widgetWalletAvailable(accountContext)
    }

    private func installHandlers() {
        let botId = peer.id
        state.widgetActionHandler = { [weak self] _, action in
            switch action {
            case let .openLink(url):
                self?.linkHandler.handle(.openLink(url))
            case let .openTelegramLink(url):
                self?.linkHandler.handle(.openTelegramLink(url))
            }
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
            guard #available(macOS 10.15, *), let accountContext = self.context as? AccountContext else {
                complete(.failure(.notAllowed))
                return
            }
            openProfileWidgetWallet(context: accountContext, bot: self.peer, call: call, complete: complete)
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
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, !request.wallet || isWalletAvailable() else {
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

private final class PeerInfoBotProfileWidgetRowView: HostedRowView {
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
        guard let item = item as? PeerInfoBotProfileWidgetRowItem else {
            return
        }
        htmlView.onContentChanged = { [weak item] _, _ in
            item?.contentDidChange()
        }
        htmlView.update(state: item.state, appearance: item.appearance, maxWidth: item.renderWidth, rendering: nil)
        needsLayout = true
    }
}

extension PeerMediaPhotosPage: @retroactive PeerInfoMediaPhotosSearchable {

}

extension StoryMediaController: @retroactive PeerMediaMyStoriesPage, @retroactive PeerInfoStoryMediaController {
    public var storyPageScrollable: PageScrollable? {
        return (view as? StoryMediaView)?.tableView
    }

    public func setPeerInfoProfileTheme(_ colors: PeerInfoStoryMediaColors?) {
        setProfileTheme(colors.map {
            StoryMediaColors(
                textColor: $0.textColor,
                grayTextColor: $0.grayTextColor,
                accentColor: $0.accentColor,
                backgroundColor: $0.backgroundColor,
                selectedImage: $0.selectedImage
            )
        })
    }
}

private final class PeerInfoStoryMediaParentAdapter: StoryMediaParentController, StoryMediaParentView {
    private weak var parent: (any PeerInfoStoryMediaParent)?

    init(_ parent: any PeerInfoStoryMediaParent) {
        self.parent = parent
    }

    var genericView: PeerInfoStoryMediaParentAdapter { self }
    var mainTable: PageScrollable? { parent?.mainTable }
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? { parent?.currentMainPage }

    func changeState() {
        parent?.changeState()
    }
}

private func peerInfoVideoAvatarState(_ state: VideoAvatarGeneratorState) -> PeerInfoVideoAvatarState {
    switch state {
    case let .start(thumb):
        return .start(thumb: thumb)
    case let .progress(progress):
        return .progress(progress)
    case let .complete(thumb, video, keyFrame):
        return .complete(thumb: thumb, video: video, keyFrame: keyFrame)
    case .error:
        return .error
    }
}

private final class PeerInfoUniqueGiftBackgroundHostAdapter: PeerInfoUniqueGiftBackgroundHost {
    private let backgroundView: UniqueGiftBackgroundView
    private var content: UniqueGiftBackgroundContent

    var view: NSView { backgroundView }
    var patternTransitionFraction: CGFloat {
        get { backgroundView.patternTransitionFraction }
        set { backgroundView.patternTransitionFraction = newValue }
    }

    init(frame: NSRect, content: UniqueGiftBackgroundContent) {
        self.backgroundView = UniqueGiftBackgroundView(frame: frame)
        self.content = content
    }

    func setEmojiStatus(_ emojiStatus: PeerEmojiStatus) {
        if let updated = UniqueGiftBackgroundContent(emojiStatus: emojiStatus) {
            self.content = updated
        }
    }

    func updateProfile(context: any AccountContextProtocol, avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint) {
        backgroundView.update(context: context, content: content, style: .profile(avatarCenter: avatarCenter, avatarSize: avatarSize, defaultHeight: defaultHeight, gradientCenter: gradientCenter))
    }
}

private final class PeerInfoMediaChatInteractionAdapter: PeerInfoMediaChatInteraction {
    let interaction: ChatInteraction

    init(interaction: ChatInteraction) {
        self.interaction = interaction
    }

    var underlying: AnyObject { interaction }
    var chatLocation: ChatLocation { interaction.chatLocation }
    var inheritedAnalyticsContext: AnalyticsContext? {
        get { interaction.inheritedAnalyticsContext }
        set { interaction.inheritedAnalyticsContext = newValue }
    }

    var presentation: PeerInfoMediaPresentation {
        Self.mapPresentation(interaction.presentation)
    }

    var presentationUpdates: Signal<PeerInfoMediaPresentation, NoError> {
        interaction.presentationUpdates |> map { Self.mapPresentation($0.value) }
    }

    func forwardSelectedOrShowRestrictionToast() {
        let presentation = interaction.presentation
        if !presentation.canInvokeBasicActions.forward {
            interaction.showRestrictionToast(MessageActionsPanelView.restrictionText(for: presentation))
        } else {
            interaction.forwardSelectedMessages()
        }
    }

    func deleteSelectedMessages() {
        interaction.deleteSelectedMessages()
    }

    func updateBasicActions(_ actions: (delete: Bool, forward: Bool)) {
        interaction.update { $0.withUpdatedBasicActions(actions) }
    }

    func canForwardMessage(_ message: Message) -> Bool {
        MessageUtils.canForwardMessage(message, chatInteraction: interaction)
    }

    func clearSelection() {
        interaction.update { $0.withoutSelectionState() }
    }

    func enterSelection() {
        interaction.update { $0.withSelectionState() }
    }

    func configureCallbacks(
        forwardMessages: @escaping ([Message]) -> Void,
        focusMessageId: @escaping (ChatFocusTarget) -> Void,
        inlineAudioPlayer: @escaping (AnyObject) -> Void,
        openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void,
        deleteMessages: @escaping ([MessageId]) -> Void
    ) {
        interaction.forwardMessages = forwardMessages
        interaction.focusMessageId = { _, focusTarget, _ in
            focusMessageId(focusTarget)
        }
        interaction.inlineAudioPlayer = { controller in
            inlineAudioPlayer(controller)
        }
        interaction.openInfo = { peerId, toChat, postId, action in
            openInfo(peerId, toChat, postId, action, Analytics.shared.unresolvedContext())
        }
        interaction.openInfoWithAnalytics = openInfo
        interaction.deleteMessages = { messageIds, _ in
            deleteMessages(messageIds)
        }
    }

    private static func mapPresentation(_ presentation: ChatPresentationInterfaceState) -> PeerInfoMediaPresentation {
        PeerInfoMediaPresentation(
            selectionState: presentation.selectionState?.selectedIds,
            isSelecting: presentation.isSelecting,
            isReporting: presentation.reportMode != nil,
            canDelete: presentation.canInvokeBasicActions.delete,
            canForward: presentation.canInvokeBasicActions.forward
        )
    }
}

private func peerMediaProfileColors(_ colors: Signal<PeerInfoMediaColors?, NoError>) -> Signal<PeerMediaProfileColors?, NoError> {
    return colors |> map { value in
        value.map {
            PeerMediaProfileColors(
                backgroundColor: $0.backgroundColor,
                textColor: $0.textColor,
                accentColor: $0.accentColor,
                borderColor: $0.borderColor,
                grayForeground: $0.grayForeground,
                grayTextColor: $0.grayTextColor,
                selectedImage: $0.selectedImage,
                unselectedImage: $0.unselectedImage
            )
        }
    }
}

func installPeerInfoUIHooks() {
    let showInlineAudioPlayer: (AnyObject, any AccountContextProtocol) -> Void = { controller, context in
        guard let controller = controller as? APController else { return }
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    }
    let showProfileMusicPlayerList: (any AccountContextProtocol, EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext) -> Void = { context, peer, musicFile, savedMusic, profileSavedMusic in
        let context = context as! AccountContext
        guard let controller = context.sharedContext.getAudioPlayer() as? APProfileSavedController,
              controller.profileMusicContext === profileSavedMusic, controller.account.id == context.account.id else { return }
        if let playlist = audioPlayerListLoomController(context: context, player: controller, source: .profile(peer, musicFile, savedMusic, profileSavedMusic)) {
            showModal(with: playlist, for: context.window)
        }
    }
    var hooks = PeerInfoUIHooks(showInlineAudioPlayer: showInlineAudioPlayer, showProfileMusicPlayerList: showProfileMusicPlayerList, activeProfileMusic: { context, peerId in
        let context = context as! AccountContext
        guard let controller = context.sharedContext.getAudioPlayer() as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == context.account.id else {
            return nil
        }
        var playing: TelegramMediaFile?
        if let entry = controller.currentSong?.entry, case let .savedMusic(reference, _) = entry {
            playing = reference.media
        }
        return (controller.currentState, controller.profileMusicContext, playing)
    })
    hooks.startProfileMusic = { context, peer, profileSavedMusic, musicFile, savedMusic in
        let controller = APProfileSavedController(context: context, peer: peer, profileMusicContext: profileSavedMusic, selectedFile: musicFile, baseRate: FastSettings.playingMusicRate, volume: FastSettings.volumeRate)
        showInlineAudioPlayer(controller, context)
        controller.start()
        showProfileMusicPlayerList(context, peer, musicFile, savedMusic, profileSavedMusic)
    }
    hooks.profileMusicPlayback = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> mapToSignal { controller in
            guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == accountId else {
                return .single(nil)
            }
            return controller.playbackPlayer
        }
    }
    hooks.profileMusicTrack = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> deliverOnMainQueue |> mapToSignal { controller -> Signal<ProfileMusicTrack?, NoError> in
            guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == accountId else {
                return .single(nil)
            }
            return controller.playbackPlayer |> deliverOnMainQueue |> mapToSignal { [weak controller] player -> Signal<ProfileMusicTrack?, NoError> in
                guard let player, case let .savedMusic(reference, _)? = controller?.currentSong?.entry else {
                    return .single(nil)
                }
                return player.status |> map { status in
                    ProfileMusicTrack(file: reference.media, playing: status.status == .playing && status.generationTimestamp > 0)
                }
            }
        }
    }
    hooks.makeVoiceChat = { context, peerId, current, callJoinPeerId, onError in
        if let activeCall = current {
            let join: (PeerId, Date?, Bool) -> Void = { joinAs, _, _ in
                _ = requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: activeCall, initialInfo: nil, joinHash: nil, reference: nil).start(next: { result in
                    switch result {
                    case let .samePeer(callContext), let .success(callContext):
                        applyGroupCallResult(context.sharedContext, callContext)
                    default:
                        onError()
                    }
                })
            }
            if let callJoinPeerId = callJoinPeerId {
                join(callJoinPeerId, nil, false)
            } else {
                selectGroupCallJoiner(context: context, peerId: peerId, completion: join)
            }
        } else {
            createVoiceChat(context: context, peerId: peerId, canBeScheduled: true)
        }
    }
    hooks.startPhoneCall = { context, peerId, isVideo in
        return phoneCall(context: context, peerId: peerId, isVideo: isVideo)
            |> deliverOnMainQueue
            |> afterNext { result in
                applyUIPCallResult(context, result)
            }
            |> map { _ in }
    }
    hooks.makeChannelEventLogController = ChannelEventLogLoomController(_:peer:)
    hooks.makeChannelBotAdminController = { context, peer, admin, callback in
        return ChannelBotAdminController(context: context, peer: peer, admin: admin, callback: callback)
    }
    hooks.addBotAsMember = addBotAsMember(context:peer:to:completion:error:)
    hooks.makeBoostChannelModalController = { context, peer, boosts, myStatus, infoOnly, autotranslationLevel in
        if let autotranslationLevel {
            return BoostChannelModalController(context: context, peer: peer, boosts: boosts, myStatus: myStatus, infoOnly: infoOnly, source: .autotranslation(autotranslationLevel))
        }
        return BoostChannelModalController(context: context, peer: peer, boosts: boosts, myStatus: myStatus)
    }
    hooks.showPhotosGallery = { context, peerId, firstStableId, delegate in
        showPhotosGallery(context: context, peerId: peerId, firstStableId: firstStableId, delegate, nil)
    }
    hooks.makeEmojiPackPreviewModalController = { context, reference in
        return StickerPackPreviewModalController(context, peerId: nil, references: [.emoji(reference)])
    }
    hooks.openMainWebApp = { context, peer in
        BrowserStateContext.get(context).open(tab: .mainapp(bot: .init(peer), source: .generic))
    }
    hooks.webAppLocationPermission = { context, peerId in
        return webAppPermissionsState(context: context, peerId: peerId) |> map { $0?.location?.isAllowed }
    }
    hooks.toggleWebAppLocationPermission = { context, peerId in
        let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: peerId) { current in
            return WebAppPermissionsState(location: WebAppPermissionsState.Location(isRequested: true, isAllowed: !(current?.location?.isAllowed ?? false)), emojiStatus: current?.emojiStatus)
        }.start()
    }
    hooks.makeMediaPhotosPage = {
        PeerMediaPhotosPage()
    }
    hooks.makeMediaPhotosController = { context, chatInteraction, threadInfo, peerId, tags, isEmbeddedInProfile, page, profileTheme in
        PeerMediaPhotosController(
            context: context,
            chatInteraction: PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId),
            threadInfo: threadInfo as? ThreadInfo,
            peerId: peerId,
            tags: tags,
            isEmbeddedInProfile: isEmbeddedInProfile,
            page: page as! PeerMediaPhotosPage,
            profileTheme: peerMediaProfileColors(profileTheme)
        )
    }
    hooks.makeMediaListController = { context, peerId, threadInfo, tags, chatInteraction, profileTheme, analyticsContext in
        let search = PeerMediaListSearch()
        let controller = PeerMediaListLoomController(
            context: context,
            peerId: peerId,
            threadInfo: threadInfo as? ThreadInfo,
            tags: tags,
            chatInteraction: PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId),
            search: search,
            profileTheme: peerMediaProfileColors(profileTheme),
            analyticsContext: analyticsContext
        )
        return (controller, search)
    }
    hooks.makeMediaSavedMessagesController = { context, peerId, isEmbeddedInProfile, profileTheme, analyticsContext in
        PeerMediaSavedMessagesController(
            context: context as! AccountContext,
            peerId: peerId,
            isEmbeddedInProfile: isEmbeddedInProfile,
            profileTheme: peerMediaProfileColors(profileTheme),
            analyticsContext: analyticsContext
        )
    }
    hooks.makeMediaPollsController = { context, peerId, isEmbeddedInProfile, profileTheme, analyticsContext in
        PeerMediaPollsController(
            context: context as! AccountContext,
            peerId: peerId,
            isEmbeddedInProfile: isEmbeddedInProfile,
            profileTheme: peerMediaProfileColors(profileTheme),
            analyticsContext: analyticsContext
        )
    }
    hooks.makeSavedPeersSearch = {
        SavedPeersMediaSearch()
    }
    hooks.makeSavedPeersController = { context, search in
        SavedPeersController(context: context, search: search as! SavedPeersMediaSearch)
    }
    hooks.openForum = { peerId, addition, context in
        ForumUI.open(peerId, addition: addition, context: context)
    }
    hooks.makeForumIconFile = ForumUI.makeIconFile(title:iconColor:isGeneral:)
    hooks.showPremiumBoarding = { context, source, openFeatures, analyticsContext in
        let mapped: PremiumLogEventsSource
        switch source {
        case .settings:
            mapped = .settings
        case .noforwards:
            mapped = .noforwards
        case let .profile(peerId):
            mapped = .profile(peerId)
        case .recommendedChannels:
            mapped = .recommended_channels
        }
        prem(with: PremiumBoardingController(context: context, source: mapped, openFeatures: openFeatures, analyticsContext: analyticsContext), for: context.window)
    }
    hooks.makePremiumShowStatusController = { context, peer in
        PremiumShowStatusController(context: context, peer: peer, source: .status)
    }
    hooks.makeShareLinkModal = { context, link in
        ShareModalController(ShareLinkObject(context, link: link))
    }
    hooks.makeShareContactModal = { context, user, analyticsContext, shareJourney in
        ShareModalController(ShareContactObject(context, user: user), analyticsContext: analyticsContext, shareJourney: shareJourney)
    }
    hooks.makeForwardMessagesModal = { context, messages in
        ShareModalController(ForwardMessagesObject(context, messages: messages))
    }
    hooks.selectReportReason = reportReasonSelector(context:)
    hooks.reportComplicated = reportComplicated(context:subject:title:)
    hooks.showCommunityView = showCommunityView(_:communityId:)
    hooks.loadSquareAvatarImageEditor = { url, context, confirm, onResult, onClose, completion in
        loadEditImageModalController(url, context: context, settings: .disableSizes(dimensions: .square, circle: true), confirm: confirm, onResult: { editedUrl, _ in
            onResult(editedUrl)
        }, onClose: onClose, completion: completion)
    }
    hooks.selectVideoAvatar = { context, path, localize, signal, confirm in
        selectVideoAvatar(context: context, path: path, localize: localize, signal: { avatarSignal in
            signal(avatarSignal |> map(peerInfoVideoAvatarState))
        }, confirm: confirm)
    }
    hooks.makeAvatarConstructorController = { context, updatePhoto, updateVideo in
        AvatarConstructorController(context, target: .avatar, videoSignal: { object in
            makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { avatarSignal in
                updateVideo(avatarSignal |> map(peerInfoVideoAvatarState))
            })
        })
    }
    hooks.showStories = { context, initialId, analyticsContext in
        StoryModalController.ShowStories(context: context as! AccountContext, isHidden: false, initialId: initialId, singlePeer: true, analyticsContext: analyticsContext)
    }
    hooks.makeStandaloneArchivedStoriesController = { context, peerId, listContext in
        StoryMediaController(context: context as! AccountContext, peerId: peerId, listContext: listContext, standalone: true, isArchived: true)
    }
    hooks.makeStoryMediaController = { context, peerId, listContext, isArchived, isEmbeddedInProfile, parent in
        let controller = StoryMediaController(context: context as! AccountContext, peerId: peerId, listContext: listContext, isArchived: isArchived, isEmbeddedInProfile: isEmbeddedInProfile)
        let adapter = parent.map(PeerInfoStoryMediaParentAdapter.init)
        controller.parentController = adapter
        return (controller, adapter)
    }
    hooks.makeGiftingController = { context, peerId, isBirthday, starGiftsContext in
        GiftingController(context: context, peerId: peerId, isBirthday: isBirthday, starGiftsContext: starGiftsContext)
    }
    hooks.makeStarGiftNftController = profileGiftQuickLookController
    hooks.makeMediaGiftsController = { context, peerId, starGiftsProfile, isEmbeddedInProfile, externalArguments in
        PeerMediaGiftsController(context: context, peerId: peerId, starGiftsProfile: starGiftsProfile, isEmbeddedInProfile: isEmbeddedInProfile, externalArguments: { external in
            externalArguments(PeerInfoMediaGiftsExternalArguments(
                setAlbum: external.setAlbum,
                setProfileColors: external.setProfileColors,
                menuItems: external.menuItems
            ))
        })
    }
    hooks.makeChatController = { context, peerId, initialAction in
        ChatController(context: context as! AccountContext, chatLocation: .peer(peerId), initialAction: initialAction)
    }
    hooks.makeChatAdditionController = { context, peerId, postId, initialAction in
        ChatAdditionController(context: context as! AccountContext, chatLocation: .peer(peerId), focusTarget: .init(messageId: postId), initialAction: initialAction)
    }
    hooks.isChatControllerForPeer = { controller, peerId, requireNoThread in
        guard let chat = controller as? ChatController else { return false }
        if requireNoThread {
            return chat.chatLocation.peerId == peerId && chat.chatLocation.threadId == nil
        }
        return chat.chatInteraction.peerId == peerId
    }
    hooks.triggerChatTranslation = { controller in
        guard let chat = controller as? ChatController, let to = chat.chatInteraction.presentation.translateState?.to else { return }
        chat.chatInteraction.translateTo(to)
    }
    hooks.openChatSearch = { controller in
        guard let chat = controller as? ChatController else { return }
        chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) }
    }
    hooks.showInlineAudioPlayerInChat = { navigation, controller in
        if let controller = controller as? APController, let chat = navigation.first({ $0 is ChatController }) as? ChatController {
            chat.showInlineAudioPlayer(controller)
            return true
        }
        return false
    }
    hooks.makeMediaChatInteraction = { context, peerId in
        PeerInfoMediaChatInteractionAdapter(interaction: ChatInteraction(chatLocation: .peer(peerId), context: context))
    }
    hooks.makeBotProfileWidgetRow = { initialSize, stableId, context, peer, widget, openPeer in
        PeerInfoBotProfileWidgetRowItem(initialSize, stableId: stableId, context: context, peer: peer, widget: widget, openPeer: openPeer)
    }
    hooks.executeInAppLink = { url, context, peerId, openInfo in
        let link = ChatHistoryLink.inApp(for: url as NSString, context: context, peerId: peerId, messageId: nil, openInfo: openInfo)
        ChatHistoryLink.execute(inapp: link)
    }
    hooks.detectLinksOnly = { attr, color in
        ChatHistoryLink.detectLinks(attr, type: [.Links], color: color)
    }
    hooks.detectAllLinks = { attr, onlyInApp, context, color, openInfo, hashtag, applyProxy in
        ChatHistoryLink.detectLinks(attr, type: [.Links, .Hashtags, .Mentions, .Ton], onlyInApp: onlyInApp, context: context, color: color, openInfo: openInfo, hashtag: hashtag, applyProxy: applyProxy)
    }
    hooks.inAppLinkString = { link in
        (link as? ChatHistoryInAppLinkValue)?.link
    }
    hooks.makePeerInfoLink = { peerId, callback in
        ChatHistoryLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: false, postId: nil, callback: { peerId, _, _, _ in
            callback(peerId)
        })
    }
    hooks.applyMessageEntities = { entities, text, context, fontSize, openInfo, textColor, linkColor, underlineLinks, isDark in
        ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: fontSize, openInfo: openInfo, textColor: textColor ?? theme.colors.text, linkColor: linkColor ?? theme.colors.link, underlineLinks: underlineLinks, isDark: isDark, bubbled: false)
    }
    hooks.multigift = { context, selected in
        multigift(context: context, selected: selected)
    }
    hooks.generateUrlTextEntities = { text in
        generateTextEntities(text, enabledTypes: [.url])
    }
    hooks.removeChatInteractively = { context, peerId, userId, deleteGroup, forceRemoveGlobally in
        removeChatInteractively(context: context, peerId: peerId, userId: userId, deleteGroup: deleteGroup, forceRemoveGlobally: forceRemoveGlobally)
    }
    hooks.joinChannel = joinChannel(context:peerId:)
    hooks.selectSearchMember = { context, peerId, title in
        let behavior: SelectPeersBehavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1, settings: []) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1, settings: [])
        return selectModalPeers(window: context.window, context: context, title: title, behavior: behavior)
    }
    hooks.selectAddMembers = { context, title, excludePeerIds, limit, confirmation, linkInvation in
        selectModalPeers(window: context.window, context: context, title: title, settings: [.contacts, .remote], excludePeerIds: excludePeerIds, limit: limit, confirmation: confirmation, linkInvation: linkInvation)
    }
    hooks.selectVerifyAccount = { context, title, excludePeerId, confirmation in
        selectModalPeers(window: context.window, context: context, title: title, limit: 1, behavior: SelectChatsBehavior(settings: [.bots, .channels, .groups, .remote], excludePeerIds: [excludePeerId], limit: 1), confirmation: confirmation)
    }
    hooks.selectGroupOrChannel = { context, title in
        selectModalPeers(window: context.window, context: context, title: title, behavior: SelectChatsBehavior(settings: [.groups, .channels], limit: 1), confirmation: { _ -> Signal<Bool, NoError> in
            return .single(true)
        })
    }
    hooks.presentBotInvitePicker = presentBotInvitePicker(context:window:bot:)
    hooks.addCaptureExclusion = { context, window, view in
        accountCaptureExclusionManager(for: context)?.addExclusion(for: window, view: view)
    }
    hooks.removeCaptureExclusion = { context, token, window in
        if let token = token as? CaptureExclusionManager.Token {
            accountCaptureExclusionManager(for: context)?.removeExclusion(token, for: window)
        }
    }
    hooks.diceAnimationEffect = { context, emoji in
        context.diceCache.animationEffect(for: emoji)
    }
    hooks.availableReactions = { context in
        context.reactions.stateValue
    }
    hooks.playConfetti = { window in
        PlayConfetti(for: window)
    }
    hooks.detectLanguage = { text in
        Translate.detectLanguage(for: text)
    }
    hooks.chatListText = { account, message in
        chatListText(account: account, for: message)
    }
    hooks.selectMediaFilePanel = { window, completion in
        filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: window, completion: completion)
    }
    hooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
    hooks.detachedWindowSideInset = DetachedWindowHeaderLayout.sideInset
    hooks.detachedWindowUsesCompactLayout = DetachedWindowHeaderLayout.usesCompactLayout(width:)
    hooks.hasUniqueGiftBackground = { emojiStatus in
        UniqueGiftBackgroundContent(emojiStatus: emojiStatus) != nil
    }
    hooks.makeUniqueGiftBackground = { frame, emojiStatus in
        UniqueGiftBackgroundContent(emojiStatus: emojiStatus).map { PeerInfoUniqueGiftBackgroundHostAdapter(frame: frame, content: $0) }
    }
    PeerInfoUIHooks.install(hooks)
    AppActions.register(.peerInfoMakeInviteLinksManager) { context, peerId in
        let manager = InviteLinkPeerManager(context: context, peerId: peerId)
        manager.loadNext()
        return (manager, manager.state |> map { $0.effectiveCount })
    }
    AppActions.register(.channelVisibilityMakeExportedInvitationController) { context, input in
        guard let invitation = input.0._invitation, let manager = input.3 as? InviteLinkPeerManager else { return nil }
        return ExportedInvitationController(invitation: invitation, peerId: input.1, isChannel: input.2, accountContext: context, manager: manager, context: manager.importer(for: invitation))
    }
    AppActions.register(.channelVisibilityInvitationImporters) { _, input in
        guard let manager = input.0 as? InviteLinkPeerManager, let invitation = input.1._invitation else { return .single([]) }
        return manager.importer(for: invitation).joined.state |> map { $0.importers.prefix(3).compactMap { $0.peer.peer } }
    }
    AppActions.register(.channelSettingsPushChatAddition) { context, peerId in
        context.bindings.rootNavigation().push(ChatAdditionController(context: context as! AccountContext, chatLocation: .peer(peerId)))
    }
    AppActions.register(.channelSettingsMakeCustomChatController) { context, input in
        ChatAdditionController(context: context as! AccountContext, chatLocation: .peer(input.0), mode: .customChatContents(contents: input.1))
    }
    AppActions.register(.channelSettingsExecuteInAppLink) { _, link in
        ChatHistoryLink.execute(inapp: ChatHistoryLink.inApp(for: link.nsstring))
    }
    var previewImageEditorHooks = PreviewSenderImageEditorHooks()
    previewImageEditorHooks.videoEditIcon = {
        EditVideoIcons.edit
    }
    previewImageEditorHooks.originalUrl = { data in
        data.unwrap(as: EditedImageData.self)?.originalUrl
    }
    previewImageEditorHooks.makePaintCanvasModal = { request in
        let data = request.existingData?.unwrap(as: EditedImageData.self) ?? EditedImageData(originalUrl: request.url)
        let options = EditImageCanvasOptions(
            onCancelled: request.onCancelled,
            exportImage: { updatedPaintings, updatedEntities, isCurrent, completion in
                guard request.beginExport() else {
                    completion(false)
                    return EmptyDisposable
                }
                var editedData = data
                editedData.paintings = updatedPaintings
                editedData.entities = updatedEntities
                var applied = false
                var finished = false
                let new = EditedImageData.generateNewUrl(data: editedData, selectedRect: CGRect(origin: .zero, size: request.image.size), selectedImageSize: request.image.size, allowsAnimation: true) |> deliverOnMainQueue |> afterDisposed {
                    Queue.mainQueue().justDispatch {
                        finished = true
                        request.updatePreview(nil)
                        request.finishRendering(applied)
                    }
                }
                let subscription = DisposableSet()
                request.setDisposable(subscription)
                request.startRendering {
                    if request.retryEditing() {
                        completion(false)
                    }
                }
                if editedData.hasAnimatedStickers {
                    let preview: Signal<CGImage, NoError> = Signal { subscriber in
                        subscriber.putNext(editedData.makeImage(request.image, interface: false))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    } |> runOn(resourcesQueue) |> deliverOnMainQueue
                    subscription.add(preview.start(next: { preview in
                        guard !finished else { return }
                        request.updatePreview(preview)
                    }))
                }
                subscription.add(request.analyticsContext.preservingPresentation(new).start(next: { result in
                    guard case let .success(new) = result, isCurrent() else {
                        if request.retryEditing() {
                            completion(false)
                        }
                        return
                    }
                    let wrapped = editedData.hasntData ? nil : OpaqueEditedImageData(editedData)
                    guard request.applyResult(new, wrapped) else { return }
                    applied = true
                    completion(true)
                }))
                return subscription
            },
            alone: true,
            analyticsContext: request.analyticsContext
        )
        return EditImageCanvasController(image: request.image, actions: data.paintings, entities: data.entities, context: request.context, updatedImage: { _, _ in }, closeHandler: {}, alone: true, options: options)
    }
    PreviewSenderImageEditorHooks.install(previewImageEditorHooks)
    installPreviewSenderChatHooks()
    AppActions.register(.previewSenderLoadEditImageModal) { context, input in
        let settings: EditControllerSettings = input.1.map { .disableSizes(dimensions: $0, circle: false) } ?? .plain
        loadEditImageModalController(input.0, context: context, settings: settings, analyticsContext: input.2, onResult: { url, editedData in
            input.3(url, editedData.map(OpaqueEditedImageData.init))
        }, onCancelled: input.4, onClose: input.5, completion: input.6)
    }
    AppActions.register(.previewSenderMakeEditImageModal) { context, input in
        let defaultData = input.1?.unwrap(as: EditedImageData.self) ?? EditedImageData(originalUrl: input.0)
        return EditImageModalController(input.0, context: context, defaultData: defaultData, canCutOut: input.2, allowsAnimation: input.3, decodedImage: input.4, analyticsContext: input.5, onResult: { url, editedData in
            input.6(url, editedData.map(OpaqueEditedImageData.init))
        }, onCancelled: input.7, onClose: input.8)
    }
    AppActions.register(.previewSenderMakeVideoEditorModal) { context, input in
        let completion: (URL, EditedVideoData?) -> Void = { new, data in
            input.5(new, data)
        }
        var native: [String: Any] = [
            "context": context,
            "url": input.0,
            "analyticsContext": input.3,
            "onCancelled": input.4,
            "completion": completion,
        ]
        if input.2 {
            native["storyAttachment"] = true
        }
        if let edited = input.1 as? EditedVideoData {
            native["edited"] = edited
        }
        guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else {
            return nil
        }
        return LoomScreens.modal("media.video_editor", environment: base, native: native)
    }
}
