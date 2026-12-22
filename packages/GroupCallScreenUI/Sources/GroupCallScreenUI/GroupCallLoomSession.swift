import ChatModeTypes
import AVFoundation
import AppAnalytics
import OnDeviceSpeech
import Foundation
import HotKey
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputView
import Strings
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox

import SwiftSignalKit
import LoomAppKit; import FoundationUtils; import Colors
import TelegramCallsCore
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMediaImages
import TelegramMedia
import TelegramTheme
import TelegramUtils
import TgVoipWebrtc

enum GroupCallSurface {
    static func make(
        data: GroupCallUIController.UIData,
        initialSize: NSSize,
        window: Window?
    ) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, avatars: LoomImageSource, session: GroupCallLoomSession) {
        let fallbackImages = (data.call.accountContext as? LoomUIContextProviding)?.loomImages
        let peerAvatars = LoomPeerAvatars.make(account: data.call.account, fallback: fallbackImages)
        let imageSource = GroupCallImageSource(avatars: peerAvatars, context: data.call.accountContext, fallback: fallbackImages)
        let session = GroupCallLoomSession(data: data, initialSize: initialSize, window: window, avatars: peerAvatars, imageSource: imageSource)
        let libraries = LoomTelegramLibraries.windowControls(pointer: { [weak session] in
            session?.pointerState(for: $0) ?? .null
        }, hasScreencastPicker: { [weak session] in session?.hasScreencastPicker == true })
        CallAsk.register()

        let media: LoomNativeControlFactory = { element, _ in
            guard element.kind == .media else { return nil }
            let source = element.style.image
            return source.hasPrefix("gcVideo:") ? session.makeVideoControl(source: source) : nil
        }

        let layers: LoomHostedLayerFactory = { element in
            let source = element.style.image
            if source.hasPrefix(GroupCallLottieLayer.prefix) { return GroupCallLottieLayer() }
            return source.hasPrefix("gcVideo:") ? session.videoRenderer(source: source)?.layer : nil
        }

        return (libraries, media, layers, imageSource, session)
    }

}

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

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        return avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard let context, let fileID = Int64(id) else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileID, file: reactionFiles[fileID], emoji: ""), size: size, playPolicy: .onceEnd, textColor: NSColor(cgColor: tint) ?? .white)
        return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
    }
}

private final class GroupCallOverlaySticker: LoomOverlayEffect {
    private let sticker: InlineStickerItemLayer
    private let playsOnce: Bool
    var layer: CALayer { sticker }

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

public final class GroupCallLoomSession: NSObject {
    public let data: GroupCallUIController.UIData
    public var disableSounds: Bool = false

    weak var window: Window?
    private weak var originView: NSView?
    private let avatars: any LoomPeerAvatarSource
    private let imageSource: GroupCallImageSource
    private var displayActivity: NSObjectProtocol?
    private var started = false
    private var stopped = false

    private let disposable = MetaDisposable()
    private let pushToTalkDisposable = MetaDisposable()
    private let requestPermissionDisposable = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let invitationFailureDisposable = MetaDisposable()
    private let audioLevelsDisposable = MetaDisposable()

    private var pushToTalk: PushToTalk?
    private var pushToTalkIsActive = false
    private var captions: CallCaptionsSession?
    private var statusBar: GroupCallStatusBar?
    private var messageEmojiPicker: LoomScreenController?
    private var messageTexts: [Int: (text: String, entities: [MessageTextEntity])] = [:]
    fileprivate var newestMessages = 0
    private weak var sharing: (any GroupCallDesktopCapturerPicker)?

    private var invitationFailures = ConferenceInvitationFailureBatch()
    private var latestInvitationLink: String?
    private var acceptsInvitationErrors = true
    private var requestedVideoSources = Set<String>()
    private var videoViews: [(endpointId: String, mode: GroupCallActiveVideo.Mode, renderer: GroupCallVideoRenderer)] = []
    private static let reactionStripId = "chat.reactions.strip.hosted"
    private var reactionStripReady = false
    private var reactionRevealSource: StickerFrameSource?
    private var reactions: AvailableReactions?
    private var isComposerOpen = false
    private let reactionsDisposable = MetaDisposable()

    private let factsPromise = Promise<GroupCallFacts>()
    private let messages = ValuePromise<[GroupCallMessagesContext.Message]>([], ignoreRepeated: true)
    private let videoRequests = ValuePromise<[PeerId: GroupCallVideoRequest]>([:], ignoreRepeated: true)
    private let activeVideos = ValuePromise<[GroupCallActiveVideo]>([], ignoreRepeated: true)
    private var shownVideos: [GroupCallActiveVideo] = [] { didSet { activeVideos.set(shownVideos) } }
    private var nextVideoOrder = 0

    private var currentSize: NSSize
    private var facts: GroupCallFacts?
    private let openedAt = Date().timeIntervalSince1970
    private var windowPinned = false
    private var windowShown = true
    private var captionsState = CallCaptionsState(status: .off)

    private var subscribers: [Int: (Value) -> Void] = [:]
    private var levelSubscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriberId = 0
    private var published: Value?

    fileprivate init(data: GroupCallUIController.UIData, initialSize: NSSize, window: Window?, avatars: any LoomPeerAvatarSource, imageSource: GroupCallImageSource) {
        self.data = data
        self.currentSize = initialSize
        self.window = window
        self.avatars = avatars
        self.imageSource = imageSource
        super.init()
    }

    private var room: CallRoomBinding?

    func register() -> String? {
        room = GroupCallScreenUIHooks.shared.callRoom?(data.call.accountContext, self)
        return room?.key
    }

    deinit {
        stop()
        room?.close()
    }

    private func peer(_ args: [Value]) -> PeerId? {
        args.first?.asString.flatMap(Int64.init).map { PeerId($0) }
    }

    public func ban(_ peer: PeerId, _ member: PeerId) {
        _ = data.peerMemberContextsManager.updateMemberBannedRights(peerId: peer, memberId: member, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).start()
    }

    public func perform(_ name: String, _ args: [Value]) {
        switch name {
        case "leave": leave(terminate: args.first?.isTruthy ?? false)
        case "toggleSpeaker": toggleSpeaker()
        case "raiseHand":
            args.first?.isTruthy == true ? self.data.call.raiseHand() : self.data.call.lowerHand()
        case "startVoiceChat": data.call.startScheduled()
        case "toggleReminder":
            self.data.call.toggleScheduledSubscription(args.first?.isTruthy ?? false)
        case "stopRecording":
            self.data.call.setShouldBeRecording(false, title: nil, videoOrientation: nil)
        case "invitePeer":
            peer(args).map { _ = self.data.call.invitePeer($0, isVideo: false) }
        case "mutePeer":
            if args.count == 2, let id = peer(args) { _ = self.data.call.updateMuteState(peerId: id, isMuted: args[1].isTruthy) }
        case "setVolume":
            if args.count == 3, let id = peer(args), let volume = args[1].asInt.flatMap(Int32.init(exactly:)) { self.data.call.setVolume(peerId: id, volume: volume, sync: args[2].isTruthy) }
        case "removeFromCall":
            peer(args).map(self.data.call.removedPeer)
        case "discardInvite":
            peer(args).map { self.data.call.kickPeer(id: $0) }
        case "sendStripReaction": sendStripReaction(args)
        case "sendMessage":
            self.sendMessage(text: args.first?.asString ?? "", entities: args.count > 1 ? args[1] : .list([]))
        case "loadMore": data.call.loadMore()
        default: break
        }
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
        case "requestVideo": requestVideo(args.first?.asList ?? [])
        case "updateSharing": updateSharing(args)
        case "playSound":
            if let sound = args.first?.asString { SoundEffectPlay.play(postbox: data.call.accountContext.account.postbox, name: sound) }
        case "showPeerMenu":
            if args.count == 2, let id = peer(args), let rows = args[1].asList { self.showPeerMenu(id, rows: rows) }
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
        if window == nil { window = view.window as? Window }
        if !subscribers.isEmpty { startIfNeeded() }
    }

    public func subscribe(messages: Int, update: @escaping (Value) -> Void) -> () -> Void {
        newestMessages = messages
        nextSubscriberId += 1
        let id = nextSubscriberId
        subscribers[id] = update
        if originView != nil { startIfNeeded() }
        published.map(update)
        return { [weak self] in
            guard let self else { return }
            self.subscribers.removeValue(forKey: id)
            if self.subscribers.isEmpty { self.stop() }
        }
    }

    public func subscribeConnection(_ update: @escaping (Value) -> Void) -> () -> Void {
        var revision = 0
        let disposable = combineLatest(queue: .mainQueue(), data.call.state, data.call.isMuted, data.call.canBeRemoved).start(next: { [weak self] state, _, canBeRemoved in
            revision += 1
            update(.record([
                "revision": .int(revision),
                "networkState": .string(state.networkState == .connected ? "connected" : "connecting"),
                "scheduled": .bool(state.scheduleTimestamp != nil),
                "canBeRemoved": .bool(canBeRemoved),
                "disableSounds": .bool(self?.disableSounds ?? true),
            ]))
        })
        return { disposable.dispose() }
    }

    public func subscribeLevels(_ update: @escaping (Value) -> Void) -> () -> Void {
        nextSubscriberId += 1
        let id = nextSubscriberId
        levelSubscribers[id] = update
        return { [weak self] in self?.levelSubscribers.removeValue(forKey: id) }
    }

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
            guard let self, window != nil, self.isComposerOpen, let view = self.originView as? LoomView else { return }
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
            let cellWidth = LoomScreens.configuration(Self.reactionStripId, account: context)?.meta["cellStride"]?.asDouble ?? 0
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
            self.publishCurrent()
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
        publishCurrent()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isComposerOpen, let view = self.originView as? LoomView, view.element(id: "reactions-list") == nil else { return }
            view.childDocuments[Self.reactionStripId] = nil
        }
    }

    @discardableResult
    private func handle(_ event: String, _ arguments: [Value] = []) -> Bool {
        (originView as? LoomView)?.handleTaking(event, arguments) ?? false
    }

    private func resolvedWindow() -> Window? {
        (originView?.window as? Window) ?? window
    }

    private func startIfNeeded() {
        guard !started, !stopped else { return }
        started = true
        setupCaptions()
        setupInvitations()
        setupVideoPipeline()
        setupStatePipeline()
        setupPushToTalk()
        setupPermissions()
        setupStatusBar()
        setupWindowHandlers()
    }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        acceptsInvitationErrors = false
        reactionsDisposable.dispose()
        captions?.setEnabled(false)
        captions = nil
        invitationFailureDisposable.dispose()
        _ = invitationFailures.take()
        data.call.setSuspendVideoChannelRequests(true)
        let allDisposables: [Disposable] = [disposable, pushToTalkDisposable, requestPermissionDisposable, actionsDisposable, audioLevelsDisposable]
        allDisposables.forEach { $0.dispose() }
        sharing?.orderOutPicker()
        statusBar = nil
        messageEmojiPicker?.closePopover()
        messageEmojiPicker = nil
        messageTexts.removeAll()
        pushToTalk = nil
        if pushToTalkIsActive { data.call.setIsMuted(action: .muted(isPushToTalkActive: false)) }
        if let displayActivity { ProcessInfo.processInfo.endActivity(displayActivity) }
        displayActivity = nil
        window?.removeAllHandlers(for: self)
        NotificationCenter.default.removeObserver(self)
    }

    private func setupCaptions() {
        let call = data.call
        guard CallCaptionsService.isAvailable, !call.isStream else { return }
        let captions = CallCaptionsSession(account: call.account, peerId: call.peerId, presentation: .latestBySpeaker) { [weak call] in call?.setIncomingAudioHandler($0) }
        captions.setSpeakers([:])
        self.captions = captions
        actionsDisposable.add((captions.isAvailable |> filter { $0 } |> take(1)).start(next: { [weak captions] _ in
            DispatchQueue.main.async { [weak captions] in captions?.restoreSaved() }
        }))
        actionsDisposable.add((captions.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.captionsState = state
            self?.publishCurrent()
        }))
    }

    private func setupInvitations() {
        actionsDisposable.add((data.call.inviteLinks |> deliverOnMainQueue).start(next: { [weak self] in self?.latestInvitationLink = $0?.listenerLink }))
        actionsDisposable.add((data.call.invitationErrors |> deliverOnMainQueue).start(next: { [weak self] error in
            guard let self, self.acceptsInvitationErrors else { return }
            if case let .privacy(peer?) = error {
                self.invitationFailures.append(peer)
                self.invitationFailureDisposable.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in self?.presentInvitationFailures() }))
            } else {
                self.handle("notice", [.string("unknownError")])
            }
        }))
    }

    private func presentInvitationFailures() {
        let peers = invitationFailures.take()
        guard acceptsInvitationErrors, !peers.isEmpty else { return }
        handle("invitationsRestricted", [
            .list(peers.map { .record(["id": .string("\($0.id.toInt64())"), "name": .string($0._asPeer().compactDisplayTitle)]) }),
            .string(latestInvitationLink ?? ""),
        ])
    }

    func shareLink(_ link: String, peerIds: Set<PeerId>) {
        guard acceptsInvitationErrors, let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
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
        let videoData = combineLatest(queue: .mainQueue(), call.members, videoRequests.get(), call.joinAsPeerIdValue, call.stateVersion |> filter { $0 > 0 } |> take(1), tick, call.state)

        actionsDisposable.add(videoData.start(next: { [weak self] members, requests, accountId, _, _, state in
            guard let self else { return }
            var participants = members?.participants ?? []
            if let idx = participants.firstIndex(where: { $0.id == .peer(accountId) }), let presentationId = state.presentationEndpointId, participants[idx].presentationDescription == nil {
                participants[idx].presentationDescription = .init(endpointId: presentationId, ssrcGroups: [], audioSsrc: nil, isPaused: false)
            }
            let mainMember = participants.first(where: { $0.id == .peer(accountId) })
            var items: [PresentationGroupCallRequestedVideo] = []
            for member in participants {
                guard case let .peer(id) = member.id, let request = requests[id] else { continue }
                if let item = member.requestedVideoChannel(minQuality: request.minVideo, maxQuality: request.maxVideo) { items.append(item) }
                if let item = member.requestedPresentationVideoChannel(minQuality: request.minPresentation, maxQuality: request.maxPresentation) { items.append(item) }
            }

            var validSources = Set<String>()
            for item in items {
                let endpointId = item.endpointId
                guard let member = participants.first(where: { p in
                    if p.id == .peer(accountId), !state.isStream {
                        if p.videoEndpointId == endpointId { return state.sources.video != nil }
                        if p.presentationEndpointId == endpointId { return state.sources.screencast != nil }
                    }
                    return p.videoEndpointId == endpointId || p.presentationEndpointId == endpointId
                }) else { continue }
                validSources.insert(endpointId)
                guard !self.requestedVideoSources.contains(endpointId) else { continue }
                self.requestedVideoSources.insert(endpointId)
                let isScreencast = member.presentationEndpointId == endpointId
                let takeVideoMode: GroupCallVideoMode = isScreencast && member.id == .peer(accountId) ? .screencast : .video
                let modes: [GroupCallActiveVideo.Mode] = endpointId == DominantVideo.streamEndpoint && state.isStream ? [.main] : [.list, .main]
                for mode in modes {
                    self.data.call.makeVideoView(endpointId: endpointId, videoMode: takeVideoMode) { [weak self] videoView in
                        guard let self, let videoView, member.peer != nil else { return }
                        videoView.setVideoContentMode(mode == .main ? .resizeAspect : .resizeAspectFill)
                        let renderer = GroupCallVideoRenderer(videoView: videoView)
                        self.videoViews.append((endpointId, mode, renderer))
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.shownVideos.append(.init(endpointId: endpointId, mode: mode, order: self.nextVideoOrder, isMirrored: renderer.isMirrored, isNative: renderer.layer == nil))
                            renderer.onMirrored = { [weak self] mirrored in
                                guard let self, let index = self.shownVideos.firstIndex(where: { $0.endpointId == endpointId && $0.mode == mode }) else { return }
                                self.shownVideos[index].isMirrored = mirrored
                            }
                            self.nextVideoOrder += 1
                        }
                    }
                }
            }

            for endpointId in Set(self.videoViews.map(\.endpointId)).subtracting(validSources) {
                self.videoViews.removeAll { $0.endpointId == endpointId }
                self.requestedVideoSources.remove(endpointId)
                DispatchQueue.main.async { [weak self] in self?.shownVideos.removeAll { $0.endpointId == endpointId } }
            }

            self.data.call.setRequestedVideoList(items: items.filter { $0.endpointId != mainMember?.videoEndpointId && $0.endpointId != mainMember?.presentationEndpointId })
        }))
    }

    private func setupStatePipeline() {
        guard let room else { return }
        let call = data.call

        actionsDisposable.add(combineLatest(queue: .mainQueue(), call.messagesState, call.accountContext.reactions.stateValue).start(next: { [weak self] state, reactions in
            guard let self else { return }
            self.reactions = reactions
            self.imageSource.updateReactions(reactions)
            self.messages.set(state.messages)
        }))

        if let window = resolvedWindow() {
            actionsDisposable.add((window.takeOcclusionState |> deliverOnMainQueue).start(next: { [weak self, weak window] _ in
                guard let self, let window, self.windowShown != window.isVisible else { return }
                self.windowShown = window.isVisible
                self.publishCurrent()
            }))
        }

        let visibleSignal = resolvedWindow().map { $0.takeOcclusionState |> map { $0.contains(.visible) } |> distinctUntilChanged } ?? .single(true)
        let fullScreenWindowSignal = resolvedWindow()?.fullScreen ?? .single(false)

        actionsDisposable.add((visibleSignal |> deliverOnMainQueue).start(next: { [weak self] visible in
            self?.data.call.setSuspendVideoChannelRequests(!visible)
            self?.captions?.setSuspended(!visible)
        }))

        let myLevelSignal = combineLatest(visibleSignal, (.single(Float(0)) |> then(call.myAudioLevel)))
            |> map { $0 ? $1 : 0 }
            |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) }
            |> distinctUntilChanged |> deliverOnMainQueue
        let peerLevelsSignal = combineLatest(visibleSignal, call.audioLevels)
            |> map { visible, values -> [PeerId: Float] in visible ? Dictionary(values.map { ($0.0, $0.2) }, uniquingKeysWith: { _, last in last }) : [:] }
            |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) }
            |> deliverOnMainQueue
        audioLevelsDisposable.set(combineLatest(queue: .mainQueue(), myLevelSignal, peerLevelsSignal).start(next: { [weak self] mine, others in
            guard let self else { return }
            let levels = Value.record([
                "own": .double(Double(mine)),
                "peers": .record(LoomRecord(Dictionary(uniqueKeysWithValues: others.map { ("\($0.key.toInt64())", Value.double(Double($0.value))) }))),
            ])
            self.levelSubscribers.values.forEach { $0(levels) }
        }))

        let invited: Signal<[(Peer, PresentationGroupCallInvitedPeer)], NoError> = call.invitedPeers |> mapToSignal { invited in
            room.invited(invited.map(\.id)) |> map { peers in invited.compactMap { item in peers[item.id].map { ($0, item) } } }
        }
        let joinAsPeer: Signal<(Peer, String?), NoError> = call.joinAsPeerIdValue |> mapToSignal { id in
            room.peer(id) |> mapToSignal { view -> Signal<(Peer, String?), NoError> in
                guard let peer = peerViewMainPeer(view) else { return .complete() }
                return .single((peer, (view.cachedData as? CachedChannelData)?.about ?? (view.cachedData as? CachedUserData)?.about))
            }
        }
        let peerView: Signal<PeerView?, NoError> = call.peerId.map { room.peer($0) |> map(Optional.init) } ?? .single(nil)

        let window = combineLatest(queue: .mainQueue(), fullScreenWindowSignal, activeVideos.get(), messages.get(), call.e2eEncryptionKeyHash)
        let facts = combineLatest(queue: .mainQueue(), call.state, call.isMuted, call.members, invited, call.summaryState, peerView, joinAsPeer, window) |> map { state, isMuted, members, invited, summary, peerView, account, window in
            GroupCallFacts(
                state: state, isMuted: isMuted, members: members, invited: invited.map { ($0.0, $0.1.state) }, summary: summary,
                chatPeer: peerView.flatMap { peerViewMainPeer($0) }, account: account, activeVideos: window.1,
                encryptionKeyEmoji: window.3.flatMap { $0.count >= 32 ? ObjcUtils.callEmojies($0.prefix(32)).emojis : nil } ?? [],
                messages: window.2, windowIsFullscreen: window.0
            )
        }
        disposable.set((facts |> deliverOnMainQueue).start(next: { [weak self] facts in
            guard let self else { return }
            self.displayActivity = self.displayActivity ?? ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Group Call")
            self.avatars.update(facts.peers)
            self.updateMessageTexts(facts.messages)
            self.captions?.setSpeakers(Dictionary(facts.participants.compactMap { peer, value in
                value.ssrc.map { ($0, peer.id) }
            }, uniquingKeysWith: { _, last in last }))
            self.facts = facts
            self.publishCurrent()
            self.factsPromise.set(.single(facts))
        }))
    }

    private func publishCurrent() {
        guard let facts else { return }
        let appConfig = data.call.accountContext.appConfiguration
        var record = facts.record
        record["width"] = .double(Double(currentSize.width))
        record["height"] = .double(Double(currentSize.height))
        record["hasChat"] = .bool(data.call.peerId != nil)
        record["callStartedAt"] = .double(openedAt)
        record["windowPinned"] = .bool(windowPinned)
        record["windowShown"] = .bool(windowShown)
        record["reactionsReady"] = .bool(reactionStripReady)
        record["videoLimit"] = .int(GroupCallsConfig(appConfig).videoLimit)
        record["conferenceLimit"] = .int(Int(appConfig.getGeneralValue("conference_call_size_limit", orElse: 10)))
        record["messageLimit"] = .int(Int(appConfig.getGeneralValue("group_call_message_length_limit", orElse: 128)))
        record["messages"] = .list(facts.messages.suffix(newestMessages).map { GroupCallFacts.messageRecord($0) })
        record["captions"] = GroupCallFacts.captionRecords(captionsState)
        record["captionStatus"] = GroupCallFacts.captionStatus(captionsState)
        let value = Value.record(record)
        guard value != published else { return }
        published = value
        subscribers.values.forEach { $0(value) }
    }

    func requestVideo(_ requests: [Value]) {
        videoRequests.set(Dictionary(requests.compactMap(GroupCallVideoRequest.parse), uniquingKeysWith: { $1 }))
    }

    func updateSharing(_ arguments: [Value]) { statusBar?.update(arguments) }

    private func setupPushToTalk() {
        guard let window = resolvedWindow() else { return }
        pushToTalk = PushToTalk(settings: voiceCallSettings(data.call.sharedContext.accountManager),
            monitor: KeyboardGlobalHandler(mode: .global), spaceMonitor: KeyboardGlobalHandler(mode: .local(WindowAttachment(window: window))))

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
                let authorized: Bool
                if #available(macOS 10.14, *) {
                    authorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                } else {
                    authorized = true
                }
                if authorized { completion(true); return }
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
            NotificationCenter.default.addObserver(self, selector: #selector(handleFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: originView)
            updateSize(originView.frame.size)
        }
        guard let window = resolvedWindow() else { return }
        windowPinned = window.level == .popUpMenu

        let onPointer: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            if let view = self?.originView as? LoomView { view.runtime.handle("playerControlsPointerMoved") }
            return .rejected
        }
        window.set(mouseHandler: onPointer, with: self, for: .mouseMoved, priority: .modal)
        window.set(mouseHandler: onPointer, with: self, for: .mouseExited, priority: .modal)

        window.set(mouseHandler: { [weak self] event in
            guard let self, event.clickCount == 2, let view = originView as? LoomView,
                  let contentView = resolvedWindow()?.contentView else { return .rejected }
            let location = contentView.convert(event.locationInWindow, from: nil)
            let topY = contentView.isFlipped ? location.y : contentView.bounds.height - location.y
            view.runtime.handle("titleBarDoubleClicked", [.double(location.x), .double(topY)])
            return .rejected
        }, with: self, for: .leftMouseUp, priority: .modal)

        for (command, event, taken) in [("toggle_camera", "toggleCamera", false), ("toggle_screen", "toggleScreen", true)] {
            window.set(shortcut: command, with: self, priority: .modal) { [weak self] _ in
                self?.handle(event) == true && taken ? .invoked : .invokeNext
            }
        }
        window.set(handler: { [weak self] _ in self?.handle("escape") == true ? .invoked : .invokeNext }, with: self, for: .Escape, priority: .modal)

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
                      window.firstResponder === input.responder else { return .rejected }
                input.applyTransform(reason)
                return .invoked
            }
        }

        window.set(responder: { [weak self] in
            guard let self else { return nil }
            self.handle("typingStarted")
            return (self.originView as? LoomView)?.textInputResponder(id: "message-input")
        }, with: self, priority: .modal)
    }

    @objc private func handleFrameChanged(_ notification: Notification) {
        if let view = notification.object as? NSView { updateSize(view.frame.size) }
    }

    private func updateSize(_ newSize: NSSize) {
        guard newSize.width > 0 && newSize.height > 0, newSize != currentSize else { return }
        currentSize = newSize
        publishCurrent()
    }

    func updateControlsAfterLayout() {
        guard let window = resolvedWindow(), let view = originView as? LoomView, view.window === window else { return }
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

    private func containsMouse(in elementID: String, window: Window) -> Bool? {
        guard let view = originView as? LoomView, view.window === window, let element = view.element(id: elementID) else { return nil }
        let location = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.bounds.contains(location) && view.rect(of: element).contains(location)
    }

    func leave(terminate: Bool) { _ = data.call.sharedContext.endGroupCall(terminate: terminate).start() }

    func openSettings(anchorID: String? = nil) {
        guard let window = resolvedWindow(),
              let controller = GroupCallSettingsController(facts: factsPromise.get(), call: data.call, captions: captions) else { return }
        let morphSource: (() -> NSView?)? = anchorID.flatMap { id in
            guard let view = originView as? LoomView else { return nil }
            return { [weak view] in view?.interactionView(id: id) }
        }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { LoomScreens.present(controller, for: window) }
    }

    func toggleSpeaker() {
        if let value = facts?.isMuted { sharing?.updateDefaultMuted(!value) }
        data.call.toggleIsMuted()
    }

    func toggleWindowFullScreen() {
        guard let window = resolvedWindow() else { return }
        window.level = .normal
        windowPinned = false
        window.toggleFullScreen(nil)
        publishCurrent()
    }

    func zoomWindow() { resolvedWindow()?.performZoom(nil) }

    func setWindowPinned(_ pinned: Bool) {
        guard let window = resolvedWindow() else { return }
        window.level = pinned ? .popUpMenu : .normal
        windowPinned = pinned
        publishCurrent()
    }

    var hasScreencastPicker: Bool { sharing?.mode == .screencast }
    func hideSharePicker() { sharing?.orderOutPicker() }

    func shareSource(_ mode: VideoSourceMacMode, takeFirst: Bool) {
        guard let facts, let window = resolvedWindow() else { return }
        let sharedContext = data.call.sharedContext
        let select: (VideoSourceMac) -> Void = { [weak self] source in
            let isScreencast = (source is DesktopCaptureSourceMac) || ((source as? CameraCaptureDevice)?.device.hasMediaType(.muxed) == true)
            if isScreencast {
                self?.data.call.requestScreencast(deviceId: source.deviceIdKey(), source: source)
            } else {
                self?.data.call.requestVideo(deviceId: source.deviceIdKey(), source: source)
            }
            self?.handle("sourcePicked")
        }

        if takeFirst {
            switch mode {
            case .video:
                let devicesContext = CallsCoreHooks.shared.devicesContext(sharedContext)
                let deviceId = devicesContext.currentCameraId
                actionsDisposable.add((devicesContext.signal |> take(1) |> deliverOnMainQueue).start(next: { devices in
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
        picker?.windowLevel = window.level
        if picker == nil && mode == .video { handle("notice", [.string("noCamera")]) }
    }

    func cancelShareVideo() { data.call.disableVideo() }
    func cancelShareScreencast() { data.call.disableScreencast() }

    func inviteMembers() {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        actionsDisposable.add(GroupCallAddmembers(data, window: window).start(next: { [weak self, weak window] peerIds, isVideo in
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
            let call = EngineCreatedGroupCall(slug: "", link: inviteLinks.listenerLink, callInfo: info)
            guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation),
                  let controller = LoomScreens.controller("calls.groupinvitelink", environment: environment, account: context, state: ["link": .string(call.link), "shareMode": .bool(true)], native: ["call": call, "presentation": presentation]) as? LoomScreenModal else { return }
            controller.screen.analyticsScreen = AnalyticsScreen(rawValue: "group_call.share_link")
            LoomScreens.present(controller, for: window)
        })
    }

    func showPeerMenu(_ peerId: PeerId, rows: [Value]) {
        guard let peer = facts?.peer(peerId),
              let view = originView as? LoomView,
              let event = view.menuEvent ?? Platform.current.input.nativeEvent else { return }
        let items = rows.compactMap { peerMenuItem($0, peer: peer) }
        guard !items.isEmpty else { return }
        LoomMenuHost.present(items, event: event, for: view, presentation: TelegramThemeHooks.shared.darkAppearance().colors)
    }

    private func peerMenuItem(_ row: Value, peer: Peer) -> ContextMenuItem? {
        guard case let .record(fields) = row else { return nil }
        if fields["separator"]?.isTruthy == true { return ContextMenuItem.separator() }
        guard let id = fields["id"]?.asString else { return nil }
        let peerId = Value.string("\(peer.id.toInt64())")
        switch id {
        case "avatar":
            return AppActions.perform(.featureMakeGroupCallAvatarMenuItem, data.call.accountContext, peer) ?? nil
        case "volume":
            return GroupCallScreenUIHooks.shared.makeVolumeMenuItem(CGFloat(fields["value"]?.asDouble ?? 1)) { [weak self] value, sync in
                self?.handle("peerVolume", [peerId, .double(Double(value)), .bool(sync)])
            }
        default:
            return ContextMenuItem(fields["title"]?.asString ?? "", handler: { [weak self] in self?.handle("peerMenuPicked", [.string(id), peerId]) }, destructive: fields["destructive"]?.isTruthy == true, itemImage: (fields["icon"]?.asString), removeTail: fields["keepTail"]?.isTruthy != true, overrideWidth: fields["width"]?.asDouble.map { CGFloat($0) })
        }
    }

    func openPeerInfo(_ peerId: PeerId) {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let accountContext = data.call.accountContext
        guard !accountContext.isExternal || (AppActions.perform(.groupCallIsExternalChatOpen, accountContext) ?? false) else { return }
        AppActions.perform(.groupCallPushPeerInfo, accountContext, (accountContext.bindings.rootNavigation(), peerId))
        accountContext.window.orderFrontRegardless()
    }

    func openMessageEmoji() {
        guard let view = originView as? LoomView,
              let input = GroupCallScreenUIHooks.shared.findRichInput(view, "message-input") else { return }
        let picker: LoomScreenController
        if let messageEmojiPicker {
            picker = messageEmojiPicker
        } else {
            guard let controller = GroupCallScreenUIHooks.shared.makeMessageEmojiPicker(data.call.accountContext, { [weak input] in
                input?.insertRichText(Updated_ChatTextInputState(string: $0))
            }, { [weak input] file in
                input?.insertRichText(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
            }) else { return }
            picker = controller
            messageEmojiPicker = controller
        }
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

    func sendMessage(text: String, entities: Value) {
        data.call.sendMessage(text: text, entities: LoomInputRichText.messageEntities(text, entities), paidStars: nil)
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
        let fromRect = rect.flatMap { $0.count == 4 ? NSMakeRect($0[0], $0[1], $0[2], $0[3]) : nil }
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
