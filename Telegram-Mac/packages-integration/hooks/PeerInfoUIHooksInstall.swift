import Cocoa
import WalletUI
import LoomAppKit; import FoundationUtils
import LoomUI
import Postbox
import TelegramCore
import TelegramCoreBackend
import SwiftSignalKit
import AppAnalytics
import FeatureScreensUI
import TelegramMedia
import AvatarEditorUI
import CallsUI
import ChatHeaderPanels
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import GalleryUI
import GroupCallScreenUI
import HostedRows
import HTMLBubbles
import ImageCanvasUI
import InputDataUI
import LockdownMode
import PeerInfoUI
import PeerMediaUI
import PremiumUI
import PreviewSenderUI
import PeerModerationUI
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

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, peer: TelegramUser, widget: BotProfileWidget, openPeer: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) {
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
        guard #available(macOS 10.15, *), let accountContext = context as? AccountContext else {
            return false
        }
        return widgetWalletAvailable(accountContext)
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

extension PeerMediaPhotosPage: @retroactive PeerInfoMediaPhotosSearchable {

}

extension StoryMediaSession: @retroactive PeerMediaMyStoriesPage, @retroactive PeerInfoStoryMediaController {
    public func setPeerInfoProfileTheme(_ colors: PeerInfoStoryMediaColors?) {
        setProfileTheme(colors.map {
            StoryMediaColors(
                text: storyMediaHex($0.textColor),
                grayText: storyMediaHex($0.grayTextColor),
                accent: storyMediaHex($0.accentColor),
                background: storyMediaHex($0.backgroundColor),
                selectedImage: $0.selectedImage
            )
        })
    }
}

private func storyMediaHex(_ color: NSColor) -> String {
    guard let rgb = color.usingColorSpace(.sRGB) else { return "text" }
    let r = Int((rgb.redComponent * 255).rounded()), g = Int((rgb.greenComponent * 255).rounded()), b = Int((rgb.blueComponent * 255).rounded()), a = Int((rgb.alphaComponent * 255).rounded())
    return String(format: "#%02x%02x%02x%02x", r, g, b, a)
}

private func peerInfoVideoAvatarState(_ state: VideoAvatarGeneratorState) -> PeerInfoVideoAvatarState {
    switch state {
    case let .start(thumb): return .start(thumb: thumb)
    case let .progress(progress): return .progress(progress)
    case let .complete(thumb, video, keyFrame): return .complete(thumb: thumb, video: video, keyFrame: keyFrame)
    case .error: return .error
    }
}

extension ChatInteraction: @retroactive PeerInfoMediaChatInteraction {
    public var underlying: AnyObject { self }
    public func forwardSelectedOrShowRestrictionToast() {
        if presentation.canInvokeBasicActions.forward {
            forwardSelectedMessages()
        } else {
            showRestrictionToast(MessageActionsRestriction.text(for: presentation))
        }
    }

    public func deleteSelectedMessages() { deleteSelectedMessages(morphRegion: nil) }
    public func updateBasicActions(_ actions: (delete: Bool, forward: Bool)) { update { $0.withUpdatedBasicActions(actions) } }
    public func canForwardMessage(_ message: Message) -> Bool { ChatModeTypes.canForwardMessage(message, chatInteraction: self) }
    public func clearSelection() { update { $0.withoutSelectionState() } }
    public func enterSelection() { update { $0.withSelectionState() } }

    public func configureCallbacks(
        forwardMessages: @escaping ([Message]) -> Void,
        focusMessageId: @escaping (ChatFocusTarget) -> Void,
        inlineAudioPlayer: @escaping (AnyObject) -> Void,
        openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void,
        deleteMessages: @escaping ([MessageId]) -> Void
    ) {
        self.forwardMessages = forwardMessages
        self.focusMessageId = { _, target, _ in focusMessageId(target) }
        self.inlineAudioPlayer = inlineAudioPlayer
        self.openInfo = { openInfo($0, $1, $2, $3, Analytics.shared.unresolvedContext()) }
        self.openInfoWithAnalytics = openInfo
        self.deleteMessages = { ids, _ in deleteMessages(ids) }
    }
}

public extension PeerInfoMediaChatInteraction where Self: ChatInteraction {
    var presentation: PeerInfoMediaPresentation { Self.mapPresentation(self.presentation) }
    var presentationUpdates: Signal<PeerInfoMediaPresentation, NoError> {
        self.presentationUpdates |> map { Self.mapPresentation($0.value) }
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

private func matchingProfileMusicController(_ controller: AnyObject?, peerId: PeerId, accountId: AccountRecordId) -> APProfileSavedController? {
    guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == accountId else {
        return nil
    }
    return controller
}

func showInlineAudioPlayer(_ controller: AnyObject, _ context: any AccountContextProtocol) {
    guard let controller = controller as? APController else { return }
    let context = context as! AccountContext
    context.sharedContext.showInlinePlayer(InlineAudioPlayerView.ContextObject(controller: controller, context: context))
}

private func showPeerInfoProfileMusicPlayerList(
    _ context: any AccountContextProtocol,
    _ peer: EnginePeer,
    _ musicFile: TelegramMediaFile,
    _ savedMusic: ProfileSavedMusicContext.State?,
    _ profileSavedMusic: ProfileSavedMusicContext
) {
    let context = context as! AccountContext
    guard let controller = context.sharedContext.getAudioPlayer() as? APProfileSavedController,
          controller.profileMusicContext === profileSavedMusic,
          controller.account.id == context.account.id else { return }
    LoomScreens.present("audio.profileplayer", context: context, native: ["player": controller, "source": AudioPlayerListSource.profile(peer, musicFile, savedMusic, profileSavedMusic)])
}

private func activePeerInfoProfileMusic(_ context: any AccountContextProtocol, _ peerId: PeerId) -> (state: ProfileSavedMusicContext.State?, context: ProfileSavedMusicContext, playing: TelegramMediaFile?)? {
    let context = context as! AccountContext
    guard let controller = matchingProfileMusicController(context.sharedContext.getAudioPlayer(), peerId: peerId, accountId: context.account.id) else {
        return nil
    }
    var playing: TelegramMediaFile?
    if let entry = controller.currentSong?.entry, case let .savedMusic(reference, _) = entry { playing = reference.media }
    return (controller.currentState, controller.profileMusicContext, playing)
}

func openVoiceChat(context: any AccountContextProtocol, peerId: PeerId, current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?, onError: @escaping () -> Void) {
    guard let activeCall = current else {
        createVoiceChat(context: context, peerId: peerId, canBeScheduled: true)
        return
    }
    let join: (PeerId, Date?, Bool) -> Void = { joinAs, _, _ in
        _ = requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: activeCall, initialInfo: nil, joinHash: nil, reference: nil).start(next: { result in
            switch result {
            case let .samePeer(callContext), let .success(callContext): applyGroupCallResult(context.sharedContext, callContext)
            default: onError()
            }
        })
    }
    if let callJoinPeerId {
        join(callJoinPeerId, nil, false)
    } else { selectGroupCallJoiner(context: context, peerId: peerId, completion: join, waiting: peerInfoActionWait(link: true)) }
}

private func premiumLogEventsSource(_ source: PeerInfoPremiumSource) -> PremiumLogEventsSource {
    switch source {
    case .settings: return .settings
    case .noforwards: return .noforwards
    case let .profile(peerId): return .profile(peerId)
    case .recommendedChannels: return .recommended_channels
    }
}

private func installPeerInfoChannelAppActions() {
    AppActions.register(.peerInfoMakeInviteLinksManager) { context, peerId in
        guard let store = (context as? AccountContext)?.loomAppData.inviteLinkStore(peerId, adminId: nil) else { return nil }
        return (store, store.state |> map { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? $0.totalCount : $0.effectiveCount })
    }
    AppActions.register(.channelSettingsMakeCustomChatController) { context, input in
        ChatController.makePage(context: context as! AccountContext, chatLocation: .peer(input.0), mode: .customChatContents(contents: input.1))
    }
}

func previewPaintInputs(_ args: LoomScreenArguments) -> (EditedImageData, EditImageCanvasOptions)? {
    guard let request: PreviewSenderPaintRequest = args.native("paint") else { return nil }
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
                if request.retryEditing() { completion(false) }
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
                    if request.retryEditing() { completion(false) }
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
    return (data, options)
}

private func installPreviewSenderEditorAppActions() {
    var previewImageEditorHooks = PreviewSenderImageEditorHooks()
    previewImageEditorHooks.originalUrl = { $0.unwrap(as: EditedImageData.self)?.originalUrl }
    PreviewSenderImageEditorHooks.install(previewImageEditorHooks)
    AppActions.register(.previewSenderLoadEditImageModal) { context, input in
        let settings: EditControllerSettings = input.1.map { .disableSizes(dimensions: $0, circle: false) } ?? .plain
        loadEditImageModalController(input.0, context: context, settings: settings, analyticsContext: input.2, onResult: { url, editedData in
            input.3(url, editedData.map(OpaqueEditedImageData.init))
        }, onCancelled: input.4, onClose: input.5, completion: input.6)
    }
}

func installPeerInfoUIHooks() {
    var hooks = PeerInfoUIHooks(
        showInlineAudioPlayer: showInlineAudioPlayer,
        showProfileMusicPlayerList: showPeerInfoProfileMusicPlayerList,
        activeProfileMusic: activePeerInfoProfileMusic
    )
    hooks.members = { context, source in
        guard let context = context as? AccountContext else { return nil }
        let manager = context.peerChannelMemberCategoriesContextsManager
        let peerId = source.peerId
        return context.loomAppData.memberList(peerId: peerId, rows: source.rows,
            loadMore: { [weak source] in source?.loadMore() },
            refresh: { [weak source] in source?.refresh($0, run: $1) },
            remove: { [weak source] in source?.remove($0, peer: $1, request: $2, failed: $3) },
            ban: { manager.updateMemberBannedRights(peerId: peerId, memberId: $0, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)) })
    }
    hooks.startProfileMusic = { context, peer, profileSavedMusic, musicFile, savedMusic in
        let controller = APProfileSavedController(context: context, peer: peer, profileMusicContext: profileSavedMusic, selectedFile: musicFile, baseRate: FastSettings.playingMusicRate, volume: FastSettings.volumeRate)
        showInlineAudioPlayer(controller, context)
        controller.start()
        showPeerInfoProfileMusicPlayerList(context, peer, musicFile, savedMusic, profileSavedMusic)
    }
    hooks.profileMusicPlayback = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> mapToSignal {
            matchingProfileMusicController($0, peerId: peerId, accountId: accountId)?.playbackPlayer ?? .single(nil)
        }
    }
    hooks.profileMusicTrack = { context, peerId in
        let context = context as! AccountContext
        let accountId = context.account.id
        return context.sharedContext.inlineAudioController |> deliverOnMainQueue |> mapToSignal { controller -> Signal<ProfileMusicTrack?, NoError> in
            guard let controller = matchingProfileMusicController(controller, peerId: peerId, accountId: accountId) else { return .single(nil) }
            return controller.playbackPlayer |> deliverOnMainQueue |> mapToSignal { [weak controller] player -> Signal<ProfileMusicTrack?, NoError> in
                guard let player, case let .savedMusic(reference, _)? = controller?.currentSong?.entry else { return .single(nil) }
                return player.status |> map { ProfileMusicTrack(file: reference.media, playing: $0.status == .playing && $0.generationTimestamp > 0) }
            }
        }
    }
    hooks.makeVoiceChat = openVoiceChat
    hooks.startPhoneCall = { context, peerId, isVideo in
        phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue |> afterNext { applyUIPCallResult(context, $0) } |> map { _ in }
    }
    hooks.addBotAsMember = { context, bot, group, added, failed in
        let request = addBotAsMember(context: context, peer: bot, to: group)
        _ = pendingToast(request, for: context.window).start(error: failed, completed: { added(group.id) })
    }
    hooks.showPhotosGallery = { showPhotosGallery(context: $0, peerId: $1, firstStableId: $2, $3, nil) }
    hooks.webAppLocationPermission = { webAppPermissionsState(context: $0, peerId: $1) |> map { $0?.location?.isAllowed } }
    hooks.toggleWebAppLocationPermission = { context, peerId in
        _ = updateWebAppPermissionsStateInteractively(context: context, peerId: peerId) { current in
            WebAppPermissionsState(location: WebAppPermissionsState.Location(isRequested: true, isAllowed: !(current?.location?.isAllowed ?? false)), emojiStatus: current?.emojiStatus)
        }.start()
    }
    hooks.makeMediaPhotosPage = { PeerMediaPhotosPage() }
    hooks.makeMediaPhotosController = { context, chatInteraction, threadInfo, peerId, tags, isEmbeddedInProfile, page, profileTheme in
        PeerMediaPhotosController(context: context, chatInteraction: PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId), threadInfo: threadInfo as? ThreadInfo, peerId: peerId, tags: tags, isEmbeddedInProfile: isEmbeddedInProfile, page: page as! PeerMediaPhotosPage, profileTheme: peerMediaProfileColors(profileTheme))
    }
    hooks.makeMediaListController = { context, peerId, threadInfo, tags, chatInteraction, profileTheme, analyticsContext in
        let search = PeerMediaListSearch()
        let controller = PeerMediaListLoomController(context: context, peerId: peerId, threadInfo: threadInfo as? ThreadInfo, tags: tags, chatInteraction: PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId), search: search, profileTheme: peerMediaProfileColors(profileTheme), analyticsContext: analyticsContext)
        return (controller, search)
    }
    hooks.makeMediaSavedMessagesController = { PeerMediaSavedMessagesController(context: $0 as! AccountContext, peerId: $1, isEmbeddedInProfile: $2, profileTheme: peerMediaProfileColors($3), analyticsContext: $4) }
    hooks.makeMediaPollsController = { PeerMediaPollsController(context: $0 as! AccountContext, peerId: $1, isEmbeddedInProfile: $2, profileTheme: peerMediaProfileColors($3), analyticsContext: $4) }

    hooks.makeSavedPeersController = SavedPeersController
    hooks.openForum = { ForumUI.open($0, addition: $1, context: $2) }
    hooks.showPremiumBoarding = { prem(with: PremiumBoardingController(context: $0, source: premiumLogEventsSource($1), openFeatures: $2, analyticsContext: $3), for: $0.window) }
    hooks.selectReportReason = reportReasonSelector(context:)
    hooks.loadSquareAvatarImageEditor = { url, context, confirm, onResult, onClose, completion in
        loadEditImageModalController(url, context: context, settings: .avatar, confirm: confirm, onResult: { editedUrl, _ in onResult(editedUrl) }, onClose: onClose, completion: completion)
    }
    hooks.selectVideoAvatar = { context, path, localize, signal, confirm in
        selectVideoAvatar(context: context, path: path, localize: localize, signal: { signal($0 |> map(peerInfoVideoAvatarState)) }, confirm: confirm)
    }
    AvatarConstructor.register { args, object in
        guard let photo: (Signal<NSImage, NoError>) -> Void = args.native("photo"), let video: (Signal<PeerInfoVideoAvatarState, NoError>) -> Void = args.native("video") else { return }
        makeAvatarVideo(object, updatePhoto: photo, updateVideo: { video($0 |> map(peerInfoVideoAvatarState)) })
    }
    hooks.showStories = { StoryModalController.ShowStories(context: $0 as! AccountContext, isHidden: false, initialId: $1, singlePeer: true, analyticsContext: $2) }
    hooks.makeStandaloneArchivedStoriesController = { StoryMediaSession.make(context: $0 as! AccountContext, peerId: $1, listContext: $2, standalone: true, isArchived: true) }
    hooks.makeStoryMediaController = { context, peerId, listContext, isArchived, isEmbeddedInProfile in
        StoryMediaSession.make(context: context as! AccountContext, peerId: peerId, listContext: listContext, isArchived: isArchived, isEmbeddedInProfile: isEmbeddedInProfile)
    }
    hooks.makeMediaGiftsController = { context, peerId, starGiftsProfile, isEmbeddedInProfile, externalArguments in
        PeerMediaGiftsController(context: context, peerId: peerId, starGiftsProfile: starGiftsProfile, isEmbeddedInProfile: isEmbeddedInProfile, externalArguments: {
            externalArguments(PeerInfoMediaGiftsExternalArguments(setAlbum: $0.setAlbum, setProfileColors: $0.setProfileColors, menuItems: $0.menuItems))
        })
    }
    hooks.makeChatController = { ChatController.makePage(context: $0 as! AccountContext, chatLocation: .peer($1), initialAction: $2) }
    hooks.makeChatAdditionController = { ChatController.makePage(context: $0 as! AccountContext, chatLocation: .peer($1), focusTarget: .init(messageId: $2), initialAction: $3, additional: true) }
    hooks.isChatControllerForPeer = { controller, peerId, requireNoThread in
        guard let chat = ChatController.binding(controller) else { return false }
        return requireNoThread ? (chat.chatLocation.peerId == peerId && chat.chatLocation.threadId == nil) : chat.chatInteraction.peerId == peerId
    }
    hooks.triggerChatTranslation = { controller in
        guard let chat = ChatController.binding(controller), let to = chat.chatInteraction.presentation.translateState?.to else { return }
        chat.chatInteraction.translateTo(to)
    }
    hooks.openChatSearch = { ChatController.binding($0)?.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) } }
    hooks.showInlineAudioPlayerInChat = { navigation, controller in
        guard let controller = controller as? APController, let chat = ChatController.binding(navigation.stack.first { ChatController.binding($0) != nil }) else { return false }
        chat.showInlineAudioPlayer(controller)
        return true
    }
    hooks.profileMedia = { context, peer, bot, archive in
        (context as? AccountContext)?.loomAppData.profileMediaSources(peer: peer, bot: bot, archive: archive)
    }
    hooks.makeMediaChatInteraction = { ChatInteraction(chatLocation: .peer($1), context: $0) }
    hooks.makeBotProfileWidgetRow = PeerInfoBotProfileWidgetRowItem.init
    hooks.removeChatInteractively = { removeChatInteractively(context: $0, peerId: $1, userId: $2, deleteGroup: $3, forceRemoveGlobally: $4) }
    hooks.selectSearchMember = { context, peerId, title in
        let source: PeerPickerSource = peerId.namespace == Namespaces.Peer.CloudGroup ? .groupMembers(peerId: peerId) : .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, settings: [])
        return LoomPeerPicker.present(window: context.window, context: context, title: title, source: source, limit: 1)
    }
    hooks.selectAddMembers = { LoomPeerPicker.present(window: $0.window, context: $0, title: $1, source: .contacts(settings: [.contacts, .remote], excludePeerIds: $2, linkInvation: $5), limit: $3, confirmation: $4) }
    hooks.selectVerifyAccount = { LoomPeerPicker.present(window: $0.window, context: $0, title: $1, source: .chats(settings: [.bots, .channels, .groups, .remote], excludePeerIds: [$2]), limit: 1, confirmation: $3) }
    hooks.selectGroupOrChannel = { LoomPeerPicker.present(window: $0.window, context: $0, title: $1, source: .chats(settings: [.groups, .channels]), limit: 1) }
    hooks.presentBotInvitePicker = LoomPeerPicker.presentBotInvite(context:window:bot:)
    hooks.addCaptureExclusion = { accountCaptureExclusionManager(for: $0)?.addExclusion(for: $1, view: $2) }
    hooks.removeCaptureExclusion = { if let token = $1 as? CaptureExclusionManager.Token { accountCaptureExclusionManager(for: $0)?.removeExclusion(token, for: $2) } }
    hooks.diceAnimationEffect = { $0.diceCache.animationEffect(for: $1) }
    hooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
    PeerInfoUIHooks.install(hooks)
    installPeerInfoChannelAppActions()
    installPreviewSenderChatHooks()
    installPreviewSenderEditorAppActions()
}
