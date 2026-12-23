import Cocoa
import Metal
import MetalEngine
import PlatformServices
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

private func storyMediaHex(_ color: PlatformColor) -> String {
    let rgb = color.sRGB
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

func peerMediaProfileColors(_ arguments: LoomScreenArguments) -> Signal<PeerMediaProfileColors?, NoError> {
    let colors: Signal<PeerInfoMediaColors?, NoError> = arguments.native("colors") ?? .single(nil)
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
    context.sharedContext.showInlinePlayer(InlineAudioPlayer(controller: controller, context: context))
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
    LoomScreens.present("audio.profileplayer", context: context, native: ["player": controller, "profile": (peer, musicFile)])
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
}

private func makePreviewPaintEditor(_ request: PreviewSenderPaintRequest) -> LoomScreenModal? {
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
    return makeImageCanvas(request.image, context: request.context, actions: data.paintings, entities: data.entities, options: options) { _, _ in } as? LoomScreenModal
}

private func installPreviewSenderEditorAppActions() {
    var previewImageEditorHooks = PreviewSenderImageEditorHooks()
    previewImageEditorHooks.originalUrl = { $0.unwrap(as: EditedImageData.self)?.originalUrl }
    previewImageEditorHooks.paint = makePreviewPaintEditor
    previewImageEditorHooks.editVideo = { context, url, edited, analytics, cancelled, completion in
        makeVideoEditor(context: context, url: url, edited: edited as? EditedVideoData, analytics: analytics, onCancelled: cancelled, completion: completion)
    }
    PreviewSenderImageEditorHooks.install(previewImageEditorHooks)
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
    hooks.openForum = { ForumUI.open($0, addition: $1, context: $2) }
    hooks.showPremiumBoarding = { prem(with: LoomScreens.controller("premium.boarding", context: $0, state: ["openFeatures": .bool($2)], native: ["source": premiumLogEventsSource($1), "analytics": $3 as Any]), for: $0.window) }
    hooks.selectReportReason = reportReasonSelector(context:)
    hooks.selectVideoAvatar = { context, path, localize, signal, confirm in
        selectVideoAvatar(context: context, path: path, localize: localize, signal: { signal($0 |> map(peerInfoVideoAvatarState)) }, confirm: confirm)
    }
    hooks.showAvatarConstructor = { context, photo, video in
        presentAvatarConstructor(context: context) { makeAvatarVideo($0, updatePhoto: photo, updateVideo: { video($0 |> map(peerInfoVideoAvatarState)) }) }
    }
    hooks.showStories = { StoryModalController.ShowStories(context: $0 as! AccountContext, isHidden: false, initialId: $1, singlePeer: true, analyticsContext: $2) }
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
    hooks.addCaptureExclusion = { if let window = $1 as? NSWindow, let view = ($2 as? LoomHost)?.appKitView { accountCaptureExclusionManager(for: $0)?.addExclusion(for: window, view: view) } else { nil } }
    hooks.removeCaptureExclusion = { if let token = $1 as? CaptureExclusionManager.Token, let window = $2 as? NSWindow { accountCaptureExclusionManager(for: $0)?.removeExclusion(token, for: window) } }
    hooks.diceAnimationEffect = { $0.diceCache.animationEffect(for: $1) }
    hooks.profileGiftDropSupportsClubLighting = { MetalProfileGiftDropLayer.supportsClubLighting }
    hooks.makeProfileGiftDropSurface = { MetalProfileGiftDropLayer.isAvailable ? MetalProfileGiftDropLayer(pass: $0) : nil }
    hooks.makeProfileGiftSymbolAtlas = { MetalProfileGiftDropLayer.symbolAtlas($0) }
    PeerInfoUIHooks.install(hooks)
    installPeerInfoChannelAppActions()
    installPreviewSenderChatHooks()
    installPreviewSenderEditorAppActions()
}

private final class MetalProfileGiftDropLayer: MetalEngineSubjectLayer, MetalEngineSubject, ProfileGiftDropSurface {
    private struct Renderer { let pipelines: [ProfileGiftDropPass: MTLRenderPipelineState]; let emptyTexture: MTLTexture }
    private final class State: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState
        required init?(device: MTLDevice) {
            guard let pipeline = renderer?.pipelines[.body] else { return nil }
            pipelineState = pipeline
        }
    }

    private static let renderer: Renderer? = {
        guard MTLCreateSystemDefaultDevice() != nil, let library = MetalEngine.shared.device.makeDefaultLibrary(),
              let dropVertex = library.makeFunction(name: "profileGiftDropVertex") else { return nil }
        let device = MetalEngine.shared.device, clubVertex = library.makeFunction(name: "profileClubVertex")
        var pipelines: [ProfileGiftDropPass: MTLRenderPipelineState] = [:]
        for pass in ProfileGiftDropPass.allCases {
            guard let vertex = pass == .club ? clubVertex : dropVertex, let fragment = library.makeFunction(name: pass.rawValue) else { if pass == .club { continue }; return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            (descriptor.vertexFunction, descriptor.fragmentFunction) = (vertex, fragment)
            let attachment = descriptor.colorAttachments[0]!
            (attachment.pixelFormat, attachment.isBlendingEnabled) = (.bgra8Unorm, true)
            (attachment.sourceRGBBlendFactor, attachment.destinationRGBBlendFactor, attachment.sourceAlphaBlendFactor, attachment.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha, .one, .oneMinusSourceAlpha)
            guard let pipeline = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else { if pass == .club { continue }; return nil }
            pipelines[pass] = pipeline
        }
        guard let empty = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)) else { return nil }
        var pixel: UInt32 = 0
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        return Renderer(pipelines: pipelines, emptyTexture: empty)
    }()

    static var isAvailable: Bool { renderer != nil }
    static var supportsClubLighting: Bool { renderer?.pipelines[.club] != nil }
    var internalData: MetalEngineSubjectInternalData?
    var layer: LoomHostLayer { self }
    private let pass: ProfileGiftDropPass
    private var parameters: ProfileGiftDropParameters?, stars: [Float] = [], symbol: MTLTexture?

    override var contentsRect: CGRect {
        get { super.contentsRect }
        set { super.contentsRect = pass == .club ? CGRect(x: newValue.minX, y: 1 - newValue.maxY, width: newValue.width, height: newValue.height) : newValue }
    }

    init(pass: ProfileGiftDropPass) { self.pass = pass; super.init(); isOpaque = false; if pass == .rim { compositingFilter = "plusL" } }
    override init(layer: Any) { self.pass = (layer as? MetalProfileGiftDropLayer)?.pass ?? .body; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setCloneLayers(_ layers: [LoomHostLayer]) { self.cloneLayers = layers.compactMap(\.appKitLayer) }
    func clear() { parameters = nil; if contents != nil { releaseSurface() } }

    func update(frame: CGRect, parameters: ProfileGiftDropParameters, stars: [Float], symbol: AnyObject?) {
        let texture = symbol as? MTLTexture
        guard self.frame != frame || self.parameters != parameters || self.stars != stars || self.symbol !== texture || contents == nil else { return }
        (self.frame, self.parameters, self.stars, self.symbol) = (frame, parameters, stars, texture)
        setNeedsUpdate()
    }

    func update(context: MetalEngineSubjectContext) {
        guard let parameters, !bounds.isEmpty else { return }
        let scale = CGFloat(parameters.geometry.w), size = RenderSize(width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()))
        guard size.width > 0, size.height > 0 else { return }
        let stars = self.stars, pass = self.pass, symbol = self.symbol
        context.renderToLayer(spec: RenderLayerSpec(size: size, prefersDedicatedSurface: true), state: State.self, layer: self) { encoder, placement in
            Self.draw(pass, encoder: encoder, rect: placement.effectiveRect, size: CGSize(width: size.width, height: size.height), parameters: parameters, stars: stars, symbol: symbol)
        }
    }

    private static func draw(_ pass: ProfileGiftDropPass, encoder: MTLRenderCommandEncoder, rect: CGRect, size: CGSize, parameters: ProfileGiftDropParameters, stars: [Float], symbol: MTLTexture?) {
        guard let renderer, let pipeline = renderer.pipelines[pass] else { return }
        encoder.setRenderPipelineState(pipeline)
        var rect = SIMD4<Float>(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)), resolution = SIMD2<Float>(Float(size.width), Float(size.height))
        encoder.setVertexBytes(&rect, length: MemoryLayout.size(ofValue: rect), index: 0)
        encoder.setVertexBytes(&resolution, length: MemoryLayout.size(ofValue: resolution), index: 1)
        let fragmentParams: [SIMD4<Float>] = pass == .rim
            ? [SIMD4(parameters.geometry.x, parameters.geometry.y, parameters.geometry.z, parameters.geometry.z), SIMD4(parameters.geometry.w, 1, parameters.geometry.z, 0)]
            : pass == .club
            ? [SIMD4(parameters.geometry.x, parameters.geometry.y, parameters.geometry.z, parameters.extra.x), parameters.motion, parameters.pullSquash]
            : [parameters.geometry, parameters.motion, parameters.pullSquash, parameters.tint, parameters.extra]
        encoder.setFragmentBytes(fragmentParams, length: MemoryLayout<SIMD4<Float>>.stride * fragmentParams.count, index: 0)
        if pass == .body || pass == .front || pass == .rim || pass == .club {
            var count = Int32(stars.count)
            if stars.isEmpty { var empty: Float = 0; encoder.setFragmentBytes(&empty, length: MemoryLayout<Float>.size, index: 1) }
            else { encoder.setFragmentBytes(stars, length: MemoryLayout<Float>.stride * stars.count, index: 1) }
            encoder.setFragmentBytes(&count, length: MemoryLayout.size(ofValue: count), index: 2)
            if pass == .body || pass == .front { encoder.setFragmentTexture(symbol ?? renderer.emptyTexture, index: 0) }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    static func symbolAtlas(_ image: CGImage) -> AnyObject? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 118, height: 64, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, 118, 64), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 118 * 64 * 4), bytesPerRow: 118 * 4)
        for (x, level) in [(0, 64), (66, 32), (100, 16)] {
            guard let pixels = PlatformImage(image).pixels(width: level, height: level) else { return nil }
            texture.replace(region: MTLRegionMake2D(x, 0, level, level), mipmapLevel: 0, withBytes: [UInt8](pixels.premultipliedRGBA), bytesPerRow: level * 4)
        }
        return texture
    }
}

extension GiftAlbumAssets: PeerInfoGiftAlbums {}
