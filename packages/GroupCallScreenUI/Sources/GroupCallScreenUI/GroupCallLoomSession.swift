import ChatModeTypes; import PlatformServices
import AppAnalytics
import OnDeviceSpeech
import Foundation
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputView
import Strings
import LoomCore
import LoomTelegram
import LoomUI
import Postbox

import SwiftSignalKit
import FoundationUtils; import Colors
import TelegramCallsCore
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMediaImages
import TelegramMedia
import TelegramTheme
import TelegramUtils
import TgVoipWebrtc

private final class GroupCallImageSource: LoomImageSource {
    private let avatars: any LoomPeerAvatarSource
    private let fallback: LoomImageSource?
    private weak var context: (any AccountContextProtocol)?
    private var reactions: AvailableReactions?
    private var reactionFiles: [Int64: TelegramMediaFile] = [:]
    private var aroundFiles: [Int64: TelegramMediaFile] = [:]

    init(avatars: any LoomPeerAvatarSource, context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.avatars = avatars
        self.context = context
        self.fallback = fallback
    }

    func updateReactions(_ reactions: AvailableReactions?) {
        guard self.reactions != reactions else { return }
        self.reactions = reactions
        reactionFiles = Dictionary((reactions?.reactions ?? []).map {
            let file = $0.centerAnimation?._parse() ?? $0.selectAnimation._parse()
            return (file.fileId.id, file)
        }, uniquingKeysWith: { _, last in last })
        aroundFiles = Dictionary((reactions?.reactions ?? []).compactMap { reaction in
            reaction.aroundAnimation.map { file in
                let parsed = file._parse()
                return (parsed.fileId.id, parsed)
            }
        }, uniquingKeysWith: { _, last in last })
    }

    func reactionFile(_ id: Int64) -> TelegramMediaFile? { reactionFiles[id] }
    func aroundFile(_ id: Int64) -> TelegramMediaFile? { aroundFiles[id] }

    func handles(_ name: String) -> Bool { avatars.handles(name) }
    func appliesTransforms(_ name: String) -> Bool { avatars.appliesTransforms(name) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        return avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        guard let context, let fileID = Int64(id) else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileID, file: reactionFiles[fileID], emoji: ""), size: size, playPolicy: .onceEnd, textColor: PlatformColor(tint))
        return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
    }
}

private final class GroupCallOverlaySticker: LoomOverlayEffect, LoomNativeContentProvider {
    private let sticker: InlineStickerItemLayer
    private let playsOnce: Bool
    var nativeContent: LoomHostLayer { sticker }

    init(_ sticker: InlineStickerItemLayer, playsOnce: Bool) {
        self.sticker = sticker
        self.playsOnce = playsOnce
    }

    func play(finished: @escaping () -> Void) {
        guard playsOnce else { return }
        sticker.triggerOnState = (.finished, { _ in finished() })
        sticker.isPlayable = true
    }
}

private final class GroupCallVideoControl: LoomNativeControl {
    private let renderer: GroupCallVideoRenderer
    var view: NSView { renderer.videoView.view }
    var hitPolicy: LoomNativeHitPolicy { .none }

    init(renderer: GroupCallVideoRenderer) { self.renderer = renderer }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) { renderer.isCovered = element.style.value > 0 }

    func frame(for rect: CGRect) -> CGRect {
        renderer.updateLayout(size: rect.size)
        return rect
    }
}

public final class GroupCallLoomSession: GroupCallRoom, LoomScreenLibrary {
    public let data: GroupCallUIController.UIData

    weak var window: CallWindow?
    private weak var originView: LoomView?
    private var cancelFrameObserver = {}
    private let avatars: any LoomPeerAvatarSource
    private let imageSource: GroupCallImageSource
    private let displayAwake = PlatformDisplayAwake(reason: "Group Call")
    private let pushToTalkDisposable = MetaDisposable()
    private let requestPermissionDisposable = MetaDisposable()

    private var pushToTalk: PushToTalk?
    private var pushToTalkIsActive = false
    private var captions: CallCaptionsSession?
    private var statusBar: GroupCallStatusBar?
    private var messageEmojiPicker: LoomScreenController?
    private var messageTexts: [Int: (text: String, entities: [MessageTextEntity])] = [:]
    private weak var sharing: (any GroupCallDesktopCapturerPicker)?

    private var requestedVideoSources = Set<String>()
    private var videoViews: [(endpointId: String, mode: GroupCallActiveVideo.Mode, renderer: GroupCallVideoRenderer)] = []
    private static let reactionStripId = "chat.reactions.bar"
    private var reactionStripReady = false
    private var reactionRevealSource: StickerFrameSource?
    private var reactions: AvailableReactions?
    private var isComposerOpen = false
    private let reactionsDisposable = MetaDisposable()

    private let factsPromise = Promise<GroupCallFacts>()
    private let videoRequests = ValuePromise<[GroupCallVideoRequest]>([], ignoreRepeated: true)
    private var videos: [GroupCallActiveVideo] = [] { didSet { shownVideos.set(videos) } }
    private var nextVideoOrder = 0

    private var windowPinned = false
    private var windowShown = true
    private var captionsState = CallCaptionsState(status: .off)

    init(data: GroupCallUIController.UIData, window: CallWindow) {
        let context = data.call.accountContext, images = (context as? LoomUIContextProviding)?.loomImages
        self.data = data
        self.window = window
        self.avatars = LoomPeerAvatars.make(account: data.call.account, fallback: images)
        self.imageSource = GroupCallImageSource(avatars: avatars, context: context, fallback: images)
        super.init(data.call)
        size = window.frame.size
    }

    func makeScreen() -> LoomScreenController? {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()),
              let register = GroupCallScreenUIHooks.shared.callRoom?(data.call.accountContext) else { return nil }
        CallAsk.register()
        return LoomScreens.controller("calls.groupcall", environment: environment, account: data.call.accountContext, state: ["session": .string(open(register))], native: ["call": self]) as? LoomScreenController
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.windowControls(pointer: { [weak self] in self?.pointerState(for: $0) ?? .null }, hasScreencastPicker: { [weak self] in self?.hasScreencastPicker == true })
        screen.media = { [weak self] element, _ in
            element.kind == .media && element.style.image.hasPrefix("gcVideo:") ? self?.makeVideoControl(source: element.style.image) : nil
        }
        screen.layers = { [weak self] element in
            let source = element.style.image
            if source.hasPrefix(GroupCallLottieLayer.prefix) { return GroupCallLottieLayer() }
            return source.hasPrefix("gcVideo:") ? self?.videoRenderer(source: source)?.layer : nil
        }
        screen.images = imageSource
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self] in self?.publish($0) }
        screen.onStateUpdate = { [weak self] in self?.updateControlsAfterLayout() }
        screen.insets = NSEdgeInsets()
        screen._frameRect = CGRect(origin: .zero, size: size)
        screen.loadViewIfNeeded()
        if let view = screen.loomView { attach(view) }
    }

    deinit { stop() }

    override func ban(_ peer: PeerId, _ member: PeerId) {
        _ = data.peerMemberContextsManager.updateMemberBannedRights(peerId: peer, memberId: member, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).start()
    }

    override func perform(_ name: String, _ args: [Value]) {
        if name == "sendStripReaction" { sendStripReaction(args) } else { super.perform(name, args) }
    }

    func publish(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "openSettings": openSettings(anchorID: args.first?.asString)
        case "toggleWindowFullScreen": toggleWindowFullScreen()
        case "zoomWindow": zoomWindow()
        case "setWindowPinned": setWindowPinned(args.first?.isTruthy ?? false)
        case "shareVideo": shareSource(.video, takeFirst: args.first?.isTruthy ?? false)
        case "cancelShareVideo": cancelShareVideo()
        case "hideSharePicker": hideSharePicker()
        case "shareScreencast": shareSource(.screencast, takeFirst: args.first?.isTruthy ?? false)
        case "cancelShareScreencast": cancelShareScreencast()
        case "inviteMembers": inviteMembers()
        case "shareInviteLinks": shareInviteLinks()
        case "requestVideo": videoRequests.set((args.first?.asList ?? []).compactMap(GroupCallVideoRequest.init))
        case "updateSharing": updateSharing(args)
        case "playSound":
            if let sound = args.first?.asString { SoundEffectPlay.play(postbox: data.call.accountContext.account.postbox, name: sound) }
        case "showPeerMenu":
            if args.count == 2, let id = peer(args) { self.showPeerMenu(id, rows: args[1]) }
        case "openPeerInfo":
            peer(args).map(self.openPeerInfo)
        case "shareLink":
            if args.count == 2, let link = args[0].asString { self.shareLink(link, peerIds: Set((args[1].asList ?? []).compactMap { self.peer([$0]) })) }
        case "openMicrophoneSettings":
            openSystemSettings(.microphone)
        case "composerOpened": composerOpened()
        case "composerClosed": composerClosed()
        case "openReactionPicker": openReactionPicker()
        case "openMessageEmoji": openMessageEmoji()
        case "openMessageLink":
            guard args.count == 2, let id = args[0].asString.flatMap(Int.init), let token = args[1].asString else { return }
            self.openMessageLink(messageID: id, token: token)
        default: break
        }
    }

    func attach(_ view: LoomView) {
        originView = view
        view.overlayEffects = { [weak self] name, size in self?.makeOverlayEffect(name, size: size) }
        if window == nil { window = view.window as? CallWindow }
        startIfNeeded()
    }

    override var isReady: Bool { originView != nil }
    override var isVisible: Signal<Bool, NoError> { resolvedWindow().map { $0.unoccluded |> distinctUntilChanged } ?? super.isVisible }
    override var isFullScreen: Signal<Bool, NoError> { resolvedWindow()?.fullScreen ?? super.isFullScreen }

    func videoRenderer(source: String) -> GroupCallVideoRenderer? {
        let parts = source.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let mode = GroupCallActiveVideo.Mode(rawValue: String(parts[1])) else { return nil }
        return videoViews.first(where: { $0.endpointId == parts[2] && $0.mode == mode })?.renderer
    }

    func makeVideoControl(source: String) -> LoomNativeControl? {
        guard let renderer = videoRenderer(source: source), renderer.layer == nil else { return nil }
        renderer.observeOcclusion(of: resolvedWindow())
        let container = LoomNativeContainer.wrapping(GroupCallVideoControl(renderer: renderer))
        container.view.layer?.zPosition = -1
        return container
    }

    private func loadReactions() {
        guard let window = resolvedWindow() else { return }
        let context = data.call.accountContext
        let builtin = context.reactions.stateValue
        let topReactions: Signal<[RecentReactionItem], NoError> = GroupCallScreenUIHooks.shared.emojiesReactions(context, 100) |> map { view in
            view.orderedItemListsViews
                .filter { $0.collectionId == Namespaces.OrderedItemList.CloudTopReactions }
                .flatMap { $0.items.compactMap { $0.contents.get(RecentReactionItem.self) } }
        }
        reactionsDisposable.set((combineLatest(queue: .mainQueue(), builtin, topReactions) |> take(1)).start(next: { [weak self, weak window] builtin, reactions in
            guard let self, window != nil, self.isComposerOpen, let view = self.originView else { return }
            let enabled = builtin?.enabled ?? []
            let rows: [Value] = reactions.map { value in
                switch value.content {
                case let .builtin(emoji): .record(["kind": .string("builtin"), "emoji": .string(emoji)])
                case .custom: .record(["kind": .string("custom")])
                case .stars: .record(["kind": .string("stars")])
                }
            }
            let enabledRows: [Value] = enabled.map { item in
                if case let .builtin(emoji) = item.value { return .record(["builtin": .bool(true), "emoji": .string(emoji)]) }
                return .record(["builtin": .bool(false)])
            }
            let cellWidth = (try? LoomScreenRegistry.entry(Self.reactionStripId)?.source.bundledDocument())?.meta["cellStride"]?.asDouble ?? 0
            view.runtime.handle("reactionsOffered", [.list(rows), .list(enabledRows), .bool(context.isPremium), .double(cellWidth)])
            guard case let .record(strip)? = view.runtime.value(of: "reactionStrip"),
                  let picks = strip["picks"]?.asList else { return }
            let available: [ContextReaction] = picks.compactMap { value in
                guard case let .record(pick) = value, let row = pick["row"]?.asInt, reactions.indices.contains(row) else { return nil }
                switch reactions[row].content {
                case .builtin:
                    guard let index = pick["enabled"]?.asInt, enabled.indices.contains(index) else { return nil }
                    let generic = enabled[index]
                    return .builtin(value: generic.value, staticFile: generic.staticIcon._parse(), selectFile: generic.selectAnimation._parse(), appearFile: generic.appearAnimation._parse(), isSelected: false)
                case let .custom(file):
                    let parsed = file._parse()
                    return .custom(value: .custom(parsed.fileId.id), fileId: parsed.fileId.id, parsed, isSelected: false)
                case .stars:
                    return nil
                }
            }
            let report: (String, [Value]) -> Void = { [weak self] name, arguments in
                switch name {
                case "add": self?.handle("reactionStripAdd", arguments)
                case "expand": self?.handle("reactionStripExpand")
                default: break
                }
            }
            let revealSource: (StickerFrameSource) -> Void = { [weak self] source in self?.reactionRevealSource = source }
            guard let child = LoomScreens.childDocument(Self.reactionStripId, account: context, native: ["reactions": available, "onEvent": report, "revealSource": revealSource]) else { return }
            view.childDocuments[Self.reactionStripId] = child
            self.reactionStripReady = true
            self.publish()
        }))
    }

    func composerOpened() {
        isComposerOpen = true
        loadReactions()
        DispatchQueue.main.async { [weak self] in
            if self?.isComposerOpen == true { self?.handle("focusMessageInput") }
        }
    }

    func composerClosed() {
        isComposerOpen = false
        reactionsDisposable.set(nil)
        reactionStripReady = false
        reactionRevealSource = nil
        messageEmojiPicker?.closePopover()
        messageEmojiPicker = nil
        publish()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isComposerOpen, let view = self.originView, view.element(id: "reactions-list") == nil else { return }
            view.childDocuments[Self.reactionStripId] = nil
        }
    }

    @discardableResult
    override func handle(_ event: String, _ arguments: [Value] = []) -> Bool {
        originView?.handleTaking(event, arguments) ?? false
    }

    private func resolvedWindow() -> CallWindow? {
        (originView?.window as? CallWindow) ?? window
    }

    override func willStart() {
        setupCaptions()
        setupVideoPipeline()
        actions.add((data.call.accountContext.reactions.stateValue |> deliverOnMainQueue).start(next: { [weak self] in
            self?.reactions = $0
            self?.imageSource.updateReactions($0)
        }))
        if let window = resolvedWindow() {
            actions.add((window.unoccluded |> deliverOnMainQueue).start(next: { [weak self, weak window] _ in
                guard let self, let window, self.windowShown != window.isVisible else { return }
                self.windowShown = window.isVisible
                self.publish()
            }))
        }
        actions.add((isVisible |> deliverOnMainQueue).start(next: { [weak self] in self?.captions?.setSuspended(!$0) }))
    }

    override func didStart() {
        setupPushToTalk()
        setupPermissions()
        setupStatusBar()
        setupWindowHandlers()
    }

    override func didStop() {
        reactionsDisposable.dispose()
        captions?.setEnabled(false)
        captions = nil
        pushToTalkDisposable.dispose()
        requestPermissionDisposable.dispose()
        sharing?.orderOutPicker()
        statusBar = nil
        messageEmojiPicker?.closePopover()
        messageEmojiPicker = nil
        messageTexts.removeAll()
        pushToTalk = nil
        if pushToTalkIsActive { data.call.setIsMuted(action: .muted(isPushToTalkActive: false)) }
        displayAwake.hold(false)
        window?.removeAllHandlers(for: self)
        cancelFrameObserver()
    }

    private func setupCaptions() {
        let call = data.call
        guard CallCaptionsService.isAvailable, !call.isStream else { return }
        let captions = CallCaptionsSession(account: call.account, peerId: call.peerId, presentation: .latestBySpeaker) { [weak call] in call?.setIncomingAudioHandler($0) }
        captions.setSpeakers([:])
        self.captions = captions
        actions.add((captions.isAvailable |> filter { $0 } |> take(1)).start(next: { [weak captions] _ in
            DispatchQueue.main.async { [weak captions] in captions?.restoreSaved() }
        }))
        actions.add((captions.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.captionsState = state
            self?.publish()
        }))
    }

    func shareLink(_ link: String, peerIds: Set<PeerId>) {
        guard !isStopped, let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        LoomScreens.present("share.modal", context: data.call.accountContext, state: ["link": .string(link)], native: ["presentation": TelegramThemeHooks.shared.darkAppearance(), "defaultSelectedIds": peerIds], window: window)
    }

    private func setupVideoPipeline() {
        let call = data.call
        func stopFailed(_ cancel: @escaping () -> Void, notice: String) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                self.data.call.toggleVideoFailed(failed: true)
                cancel()
                self.handle("notice", [.string(notice)])
                delay(0.2) { [weak self] in self?.data.call.toggleVideoFailed(failed: false) }
            }
        }
        call.mustStopVideo = stopFailed({ [weak self] in self?.cancelShareVideo() }, notice: "videoFailed")
        call.mustStopSharing = stopFailed({ [weak self] in self?.cancelShareScreencast() }, notice: "screencastFailed")

        let tick: Signal<Bool, NoError> = (.single(true) |> then(.single(true) |> delay(1.0, queue: .mainQueue()))) |> restart
        let videoData = combineLatest(queue: .mainQueue(), call.members, videoRequests.get(), call.stateVersion |> filter { $0 > 0 } |> take(1), tick)

        actions.add(videoData.start(next: { [weak self] members, requests, _, _ in
            guard let self else { return }
            for request in requests where self.requestedVideoSources.insert(request.endpointId).inserted {
                let endpointId = request.endpointId
                for mode in request.modes {
                    self.data.call.makeVideoView(endpointId: endpointId, videoMode: request.isLocal && request.isScreencast ? .screencast : .video) { [weak self] videoView in
                        guard let self, let videoView else { return }
                        videoView.setVideoContentMode(mode == .main ? .resizeAspect : .resizeAspectFill)
                        let renderer = GroupCallVideoRenderer(videoView: videoView)
                        self.videoViews.append((endpointId, mode, renderer))
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.videos.append(.init(endpointId: endpointId, mode: mode, order: self.nextVideoOrder, isMirrored: renderer.isMirrored, isNative: renderer.layer == nil))
                            renderer.onMirrored = { [weak self] mirrored in
                                guard let self, let index = self.videos.firstIndex(where: { $0.endpointId == endpointId && $0.mode == mode }) else { return }
                                self.videos[index].isMirrored = mirrored
                            }
                            self.nextVideoOrder += 1
                        }
                    }
                }
            }

            for endpointId in Set(self.videoViews.map(\.endpointId)).subtracting(requests.map(\.endpointId)) {
                self.videoViews.removeAll { $0.endpointId == endpointId }
                self.requestedVideoSources.remove(endpointId)
                DispatchQueue.main.async { [weak self] in self?.videos.removeAll { $0.endpointId == endpointId } }
            }

            self.data.call.setRequestedVideoList(items: requests.compactMap { $0.channel(in: members?.participants ?? []) })
        }))
    }

    override func present(_ facts: GroupCallFacts) {
        displayAwake.hold(true)
        avatars.update(facts.peers)
        updateMessageTexts(facts.messages)
        captions?.setSpeakers(Dictionary(facts.participants.compactMap { peer, value in value.ssrc.map { ($0, peer.id) } }, uniquingKeysWith: { _, last in last }))
        factsPromise.set(.single(facts))
    }

    override var hostRecord: LoomRecord {
        ["windowPinned": .bool(windowPinned), "windowShown": .bool(windowShown), "reactionsReady": .bool(reactionStripReady),
         "captions": Self.captionRecords(captionsState), "captionStatus": Self.captionStatus(captionsState)]
    }

    static func captionRecords(_ state: CallCaptionsState) -> Value {
        .list(state.lines.map { .record(["speaker": .int(Int($0.speaker)), "text": .string($0.text)]) })
    }

    static func captionStatus(_ state: CallCaptionsState) -> Value {
        switch state.status {
        case .off: return "off"
        case .downloading: return "downloading"
        case .preparing: return "preparing"
        case .active: return "active"
        case .unavailable: return "unavailable"
        case .failed: return "failed"
        }
    }

    func updateSharing(_ arguments: [Value]) { statusBar?.update(arguments) }

    private func setupPushToTalk() {
        guard let window = resolvedWindow() else { return }
        let spaceMonitor = KeyboardGlobalHandler(mode: .local(window, isTyping: { [weak window] in window?.isEditingText == true }))
        pushToTalk = PushToTalk(settings: voiceCallSettings(data.call.sharedContext.accountManager),
            monitor: KeyboardGlobalHandler(mode: .global), spaceMonitor: spaceMonitor)

        pushToTalkDisposable.set(combineLatest(queue: .mainQueue(), data.call.state, data.call.isMuted).start(next: { [weak self] state, isMuted in
            self?.pushToTalk?.update = { [weak self] event in
                guard let self else { return }
                let transition = pushToTalkTransition(event, isConnected: state.networkState == .connected, isMuted: isMuted, canUnmute: state.muteState?.canUnmute, isActive: self.pushToTalkIsActive)
                if let action = transition.action { self.data.call.setIsMuted(action: action) }
                self.pushToTalkIsActive = transition.isActive
            }
        }))
    }

    private func setupPermissions() {
        data.call.permissions = { [weak self] action, completion in
            switch action {
            case .unmuted, .muted(isPushToTalkActive: true):
                if Platform.current.capturePermissions.status(of: .audio) == .granted { completion(true); return }
                self?.requestPermissionDisposable.set(requestMicrophonePermission().start(next: { [weak self] permission in
                    completion(false)
                    if !permission { self?.handle("microphoneDenied") }
                }))
            default:
                self?.requestPermissionDisposable.set(nil)
                completion(true)
            }
        }
    }

    private func setupStatusBar() {
        statusBar = GroupCallStatusBar(sharedContext: data.call.sharedContext) { [weak self] in self?.handle("sharingMenu", [.string($0)]) }
    }

    private func setupWindowHandlers() {
        if let originView {
            originView.postsFrameChangedNotifications = true
            cancelFrameObserver = observeFrame(of: originView) { [weak self] in if let self, let view = self.originView { resize(view.frame.size) } }
            resize(originView.frame.size)
        }
        guard let window = resolvedWindow() else { return }
        windowPinned = window.isPinned

        let onPointer: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] _ in
            if let view = self?.originView { view.runtime.handle("playerControlsPointerMoved") }
            return .rejected
        }
        window.set(.mouseMoved, with: self, priority: .modal, onPointer)
        window.set(.mouseExited, with: self, priority: .modal, onPointer)

        window.set(.mouseUp, with: self, priority: .modal) { [weak self] event in
            guard let self, event.clickCount == 2, let view = originView,
                  let location = resolvedWindow()?.contentPoint(of: event) else { return .rejected }
            view.runtime.handle("titleBarDoubleClicked", [.double(location.x), .double(location.y)])
            return .rejected
        }

        for (command, event, taken) in [("toggle_camera", "toggleCamera", false), ("toggle_screen", "toggleScreen", true)] {
            window.set(shortcut: command, with: self, priority: .modal) { [weak self] _ in
                self?.handle(event) == true && taken ? .invoked : .invokeNext
            }
        }
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in self?.handle("escape") == true ? .invoked : .invokeNext }

        let formatShortcuts: [(String, InputViewTransformReason)] = [
            ("markdown_bold", .attribute(.bold)),
            ("markdown_italic", .attribute(.italic)),
            ("markdown_url", .url),
            ("markdown_underline", .attribute(.underline)),
            ("markdown_strikethrough", .attribute(.strikethrough)),
            ("markdown_spoiler", .attribute(.spoiler)),
            ("markdown_remove_formatting", .clear),
        ]
        for (command, reason) in formatShortcuts {
            window.set(shortcut: command, with: self, priority: .modal) { [weak self, weak window] _ in
                guard let self, let window, self.isComposerOpen, let view = self.originView,
                      let input = GroupCallScreenUIHooks.shared.findRichInput(view, "message-input"),
                      window.focusTarget === input.focusTarget else { return .rejected }
                input.applyTransform(reason)
                return .invoked
            }
        }

        window.set(responder: { [weak self] in
            guard let self else { return nil }
            self.handle("typingStarted")
            return self.originView?.textInputResponder(id: "message-input")
        }, with: self, priority: .modal, ignoreKeys: [])
    }

    func updateControlsAfterLayout() {
        guard let window = resolvedWindow(), let view = originView, view.window === window else { return }
        view.runtime.handle("playerControlsLayout")
    }

    fileprivate func pointerState(for elementID: String) -> Value {
        guard let window = resolvedWindow() else { return .null }
        return .record([
            "inside": elementID.isEmpty ? .null : containsMouse(in: elementID, window: window).map(Value.bool) ?? .null,
            "keyWindow": .bool(window.isKeyWindow),
            "menuOpen": .bool(LoomMenuPresenter.isShown),
        ])
    }

    private func containsMouse(in elementID: String, window: CallWindow) -> Bool? {
        guard let view = originView, view.window === window, let element = view.element(id: elementID) else { return nil }
        let location = view.convert(window.pointerLocation, from: nil)
        return view.bounds.contains(location) && view.rect(of: element).contains(location)
    }

    override func leave(terminate: Bool) { _ = data.call.sharedContext.endGroupCall(terminate: terminate).start() }

    func openSettings(anchorID: String? = nil) {
        guard let window = resolvedWindow() else { return }
        let morphSource: (() -> AnyObject?)? = anchorID.flatMap { id in
            guard let view = originView else { return nil }
            return { [weak view] in view?.interactionView(id: id) }
        }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { GroupCallSettingsInput.open(call: data.call, captions: captions, facts: factsPromise.get(), window: window) }
    }

    override func toggleSpeaker() {
        if let value = facts?.isMuted { sharing?.updateDefaultMuted(!value) }
        super.toggleSpeaker()
    }

    func toggleWindowFullScreen() {
        guard let window = resolvedWindow() else { return }
        window.isPinned = false
        windowPinned = false
        window.toggleFullScreen(nil)
        publish()
    }

    func zoomWindow() { resolvedWindow()?.performZoom(nil) }

    func setWindowPinned(_ pinned: Bool) {
        guard let window = resolvedWindow() else { return }
        window.isPinned = pinned
        windowPinned = pinned
        publish()
    }

    var hasScreencastPicker: Bool { sharing?.mode == .screencast }
    func hideSharePicker() { sharing?.orderOutPicker() }

    func shareSource(_ mode: VideoSourceMacMode, takeFirst: Bool) {
        guard let facts, let window = resolvedWindow() else { return }
        let sharedContext = data.call.sharedContext
        let select: (VideoSourceMac) -> Void = { [weak self] source in
            let isScreencast = (source is DesktopCaptureSourceMac) || ((source as? CameraCaptureDevice)?.device.capturesMuxedMedia == true)
            if isScreencast {
                self?.data.call.requestScreencast(deviceId: source.deviceIdKey())
            } else {
                self?.data.call.requestVideo(deviceId: source.deviceIdKey())
            }
            self?.handle("sourcePicked")
        }

        if takeFirst {
            switch mode {
            case .video:
                let devicesContext = CallsCoreHooks.shared.devicesContext(sharedContext)
                let deviceId = devicesContext.currentCameraId
                actions.add((devicesContext.signal |> take(1) |> deliverOnMainQueue).start(next: { devices in
                    let device = devices.camera.first { FastSettings.defaultVideoShare() == $0.uniqueID } ?? devices.camera.first { deviceId == $0.uniqueID }
                    if let device { select(CameraCaptureDevice(device)) }
                }))
            case .screencast:
                let screens = DesktopCaptureSourceManagerMac(_s: ()).list()
                let windows = DesktopCaptureSourceManagerMac(_w: ()).list()
                let target = FastSettings.defaultScreenShare()
                if let first = screens.first(where: { $0.uniqueKey() == target }) ?? windows.first(where: { $0.uniqueKey() == target }) ?? screens.first {
                    select(first)
                }
            }
            return
        }

        if let sharing, sharing.mode == mode { sharing.orderFrontPicker(); return }
        sharing?.orderOutPicker()
        let picker = GroupCallScreenUIHooks.shared.presentDesktopCapturerWindow(mode, { [weak self] source, wantsToSpeak in
            guard let self else { return }
            guard !wantsToSpeak != self.facts?.isMuted else { select(source); return }
            _ = (self.data.call.state |> map { ($0.muteState == nil && wantsToSpeak) || ($0.muteState != nil && !wantsToSpeak) } |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(completed: { select(source) })
            self.data.call.toggleIsMuted()
        }, CallsCoreHooks.shared.devicesContext(sharedContext), facts.isMuted, data.call.accountContext)
        sharing = picker
        picker?.matchLevel(of: window)
        if picker == nil && mode == .video { handle("notice", [.string("noCamera")]) }
    }

    func cancelShareVideo() { data.call.disableVideo() }
    func cancelShareScreencast() { data.call.disableScreencast() }

    func inviteMembers() {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        actions.add(GroupCallAddmembers(data, window: window).start(next: { [weak self, weak window] peerIds, isVideo in
            guard let self, window != nil else { return }
            let ids = conferenceInvitationPeerIds(peerIds)
            let invited = ids.reduce(false) { self.data.call.invitePeer($1, isVideo: isVideo) || $0 }
            if invited {
                self.handle("membersInvited", [.bool(self.data.call.isConference)])
            } else if !ids.isEmpty {
                self.handle("notice", [.string("inviteFailed")])
            }
        }))
    }

    func shareInviteLinks() {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let context = data.call.accountContext
        _ = (combineLatest(data.call.state, data.call.callInfo, data.call.inviteLinks) |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak window] _, info, inviteLinks in
            guard let window, let info, let inviteLinks, !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
            let presentation = TelegramThemeHooks.shared.darkAppearance()
            guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation),
                  let controller = LoomScreens.controller("calls.groupinvitelink", environment: environment, account: context, state: ["link": .string(inviteLinks.listenerLink), "shareMode": .bool(true)], native: ["conference": "\(info.id):\(info.accessHash)", "canRevoke": info.isCreator, "presentation": presentation]) as? LoomScreenModal else { return }
            controller.screen.onPublish = { [weak controller] value in
                let window = controller?.window ?? context.window
                guard value.asString != nil, !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
                LoomScreens.present("share.modal", context: context, state: ["link": value], native: ["presentation": presentation], window: window)
            }
            controller.screen.analyticsScreen = AnalyticsScreen(rawValue: "group_call.share_link")
            LoomScreens.present(controller, for: window)
        })
    }

    func showPeerMenu(_ peerId: PeerId, rows: Value) {
        guard let peer = facts?.peer(peerId),
              let view = originView,
              let event = view.menuEvent ?? Platform.current.input.nativeEvent else { return }
        let context = data.call.accountContext
        let items = LoomMenuHost.items(rows, custom: { _ in (AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer) ?? nil).map { [$0] } ?? [] }) { [weak self] id in
            self?.handle("peerMenuPicked", [id, .string("\(peerId.toInt64())")])
        }
        guard !items.isEmpty else { return }
        LoomMenuHost.present(items, event: event, for: view, presentation: TelegramThemeHooks.shared.darkAppearance().colors)
    }

    func openPeerInfo(_ peerId: PeerId) {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let accountContext = data.call.accountContext
        guard !accountContext.isExternal || (AppActions.perform(.groupCallIsExternalChatOpen, accountContext) ?? false) else { return }
        AppActions.perform(.groupCallPushPeerInfo, accountContext, (accountContext.bindings.rootNavigation(), peerId))
        accountContext.window.orderFrontRegardless()
    }

    func openMessageEmoji() {
        guard let view = originView,
              let input = GroupCallScreenUIHooks.shared.findRichInput(view, "message-input") else { return }
        if messageEmojiPicker == nil {
            guard let controller = LoomScreens.controller("entertainment.emojies", context: data.call.accountContext, state: ["input": true],
                native: ["presentation": TelegramThemeHooks.shared.darkAppearance()]) as? LoomScreenController else { return }
            controller.onResult = { [weak input, weak controller] value in
                if case let .record(record) = value, let file = controller?.stickerFiles.file(record["file"]?.text ?? "") {
                    input?.insertRichText(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
                } else if let text = value.asString { input?.insertRichText(Updated_ChatTextInputState(string: text)) }
            }
            messageEmojiPicker = controller
        }
        guard let picker = messageEmojiPicker else { return }
        LoomPopovers.show(picker, in: view, element: "message-emoji-btn", isStatic: true)
    }

    private func updateMessageTexts(_ messages: [GroupCallMessagesContext.Message]) {
        messageTexts = Dictionary(messages.suffix(newestMessages).map { ($0.stableId, ($0.text, $0.entities)) }, uniquingKeysWith: { _, last in last })
    }

    func openMessageLink(messageID: Int, token: String) {
        guard let message = messageTexts[messageID], let location = Int(token),
              let link = AppActions.perform(.groupCallMessageLink, data.call.accountContext, (message.text, message.entities, location)) ?? nil,
              let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        LinkHooks.shared.globalLinkExecutor().processURL(link)
    }

    func sendStripReaction(_ arguments: [Value]) {
        guard case let .record(reaction)? = arguments.first else { return }
        let item: UpdateMessageReaction
        if let emoji = reaction["emoji"]?.asString {
            item = .builtin(emoji)
        } else if let fileId = reaction["fileId"]?.asString.flatMap(Int64.init) {
            item = .custom(fileId: fileId, file: nil)
        } else {
            return
        }
        let rect = arguments.count > 1 ? arguments[1].asList?.compactMap(\.asDouble) : nil
        let fromRect = rect.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
        DispatchQueue.main.async { [weak self] in
            self?.sendReaction(GroupCallReactionAction(item: item, fromRect: fromRect))
        }
    }

    func openReactionPicker() {
        guard isComposerOpen, let source = reactionRevealSource, let window = resolvedWindow() else { return }
        let context = data.call.accountContext
        let close: () -> Void = { [weak self] in self?.handle("reactionPickerClosed") }
        AppActions.perform(.groupCallShowReactionsWindow, context, (context.peerId, { [weak self] sticker, fromRect in
            let parsed = sticker.file._parse()
            let item: UpdateMessageReaction = parsed.stickerText.map { .builtin($0) } ?? .custom(fileId: parsed.fileId.id, file: parsed)
            self?.handle("reactionPickedFromStrip")
            self?.sendReaction(GroupCallReactionAction(item: item, fromRect: fromRect))
        }, close, TelegramThemeHooks.shared.darkAppearance(), "", window, source))
    }

    func sendReaction(_ action: GroupCallReactionAction) {
        let resolved: (fileId: Int64?, effectFileId: Int64?, custom: Bool, text: String?)
        if let native = reactions?.reactions.first(where: { $0.value == action.item.reaction }) {
            let file = native.centerAnimation?._parse() ?? native.selectAnimation._parse()
            resolved = (file.fileId.id, native.aroundAnimation?._parse().fileId.id, false, native.title)
        } else if case let .custom(fileId, file) = action.item {
            resolved = (fileId, nil, true, file?.customEmojiText)
        } else {
            return
        }
        guard let reactionFileId = resolved.fileId, let emojiText = resolved.text else { return }
        let from: Value = if let fromRect = action.fromRect, let view = originView {
            .list([view.convert(fromRect, from: nil)].flatMap { [$0.minX, $0.minY, $0.width, $0.height] }.map { .double(Double($0)) })
        } else {
            .null
        }
        handle("reactionSent", [.string(String(reactionFileId)), from, resolved.effectFileId.map { .string(String($0)) } ?? .null, .bool(resolved.custom)])
        data.call.sendMessage(text: emojiText, entities: [MessageTextEntity(range: 0 ..< emojiText.length, type: .CustomEmoji(stickerPack: nil, fileId: reactionFileId))], paidStars: nil)
    }

    private func makeOverlayEffect(_ name: String, size: CGSize) -> LoomOverlayEffect? {
        let parts = name.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let fileId = Int64(parts[1]) else { return nil }
        let context = data.call.accountContext
        switch parts[0] {
        case "sticker":
            let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: imageSource.reactionFile(fileId), emoji: ""), size: size)
            sticker.superview = originView
            return GroupCallOverlaySticker(sticker, playsOnce: false)
        case "around":
            guard let file = imageSource.aroundFile(fileId) else { return nil }
            let sticker = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .playCount(1))
            sticker.superview = originView
            return GroupCallOverlaySticker(sticker, playsOnce: true)
        case "effect":
            return GroupCallScreenUIHooks.shared.makeCustomReactionEffect(context, fileId, size)
        default:
            return nil
        }
    }

}

enum CallAsk {
    static func register() { LoomAsk.palettes["call"] = { TelegramThemeHooks.shared.darkAppearance() } }
}
