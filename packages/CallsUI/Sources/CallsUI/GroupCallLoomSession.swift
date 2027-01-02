import AppAnalytics
import ChatModeTypes
import Colors
import FeatureNavigation
import Foundation
import FoundationUtils
import InAppSettings
import InputDataUI
import InputTextView
import InputView
import LoomApp
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import LottiePlayer
import OnDeviceSpeech
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

enum GroupCallCamera {
    static func withoutPicker(saved: String?, chosen: String?, among inputs: [PlatformCaptureInput]) -> PlatformCaptureInput? {
        let cameras = inputs.filter { $0.isConnected && !$0.isSuspended && $0.capturesVideo }
        return cameras.first { $0.uniqueID == saved } ?? cameras.first { $0.uniqueID == chosen } ?? cameras.first
    }
}

enum GroupCallSharingStep {
    case mute, share, unmute

    static func steps(wantsToSpeak: Bool, isMuted: Bool) -> [GroupCallSharingStep] {
        switch (wantsToSpeak, isMuted) {
        case (false, false): [.mute, .share]
        case (true, true): [.share, .unmute]
        case (true, false), (false, true): [.share]
        }
    }
}

extension PresentationGroupCallMuteAction {
    func startsSpeaking(whenAnswered isGranted: Bool) -> Bool {
        isGranted && self == .unmuted
    }
}

extension PresentationGroupCallMembers {
    var peerIds: [EnginePeer.Id] { participants.compactMap { if case let .peer(id) = $0.id { id } else { nil } } }
}

public final class GroupCallLoomSession: LoomScreenLibrary, LoomPageBackend {
    public let call: PresentationGroupCall
    public var disableSounds = false

    private weak var window: CallWindow?
    private weak var originView: (any LoomPageView)?
    private let avatars: any LoomPeerAvatarSource
    private var reactionFiles: [Int64: TelegramMediaFile] = [:]
    private var frames: [Int64: EmojiFrameRegistration] = [:]
    private let displayAwake = PlatformDisplayAwake(reason: "Group Call")
    private let actions = DisposableSet()
    private let requestPermissionDisposable = MetaDisposable()
    private let reactionsDisposable = MetaDisposable()
    private let invitationFailureDisposable = MetaDisposable()

    private let videoRequests = ValuePromise<[GroupCallVideoRequest]>([], ignoreRepeated: true)
    private let shownVideos = ValuePromise<[GroupCallActiveVideo]>([], ignoreRepeated: true)
    private var videos: [(shown: GroupCallActiveVideo, picture: GroupCallVideoRenderer)] = [] {
        didSet { DispatchQueue.main.async { [shownVideos, shown = videos.map(\.shown)] in shownVideos.set(shown) } }
    }
    private var nextVideoOrder = 0
    private var availableReactions: AvailableReactions?
    private var offered: [RecentReactionItem] = []
    private var facts: GroupCallFacts?
    private var newestMessages = 0
    private var isStopped = false
    private var isStarted = false
    private let openedAt = Date().timeIntervalSince1970
    private var invitationFailures = ConferenceInvitationFailureBatch()
    private var invitationLink: String?
    private var activeSubscribers = 0
    private let publishedRoom = ValuePromise<Value?>(nil, ignoreRepeated: true)
    private let publishedLevels = ValuePipe<Value>()
    private let factsPromise = Promise<GroupCallFacts>()

    private var pushToTalk: PushToTalk?
    private var pushToTalkIsActive = false
    private var captions: CallCaptionsSession?
    private var statusBar: GroupCallStatusBar?
    private var messageEmojiPicker: LoomScreenController?
    private weak var sharing: (any DesktopCapturePicker)?

    private static let reactionStripId = "chat.reactions.bar"
    private var reactionStripReady = false
    private var reactionRevealSource: StickerFrameSource?
    private var isComposerOpen = false
    private var windowShown = true
    private var captionsState = CallCaptionsState(status: .off)

    private var activeWindow: CallWindow? { (originView?.window as? CallWindow) ?? window }

    init(call: PresentationGroupCall, window: CallWindow) {
        let context = call.accountContext, images = (context as? LoomUIContextProviding)?.loomImages
        self.call = call
        self.window = window
        self.avatars = LoomPeerAvatars.make(account: call.account, fallback: images)
        [requestPermissionDisposable, reactionsDisposable, invitationFailureDisposable].forEach(actions.add)
    }

    deinit { stop() }

    func makeScreen() -> LoomScreenController? {
        guard let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
        return LoomScreens.controller("calls.groupcall", environment: environment, account: call.accountContext, native: ["call": self]) as? LoomScreenController
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.windowControls(pointer: { [weak self] in self?.pointerState(for: $0) ?? .null }, hasScreencastPicker: { [weak self] in self?.sharing?.mode == .screencast })
        screen.media = { [weak self] element, _ in
            element.kind == .media && element.style.image.hasPrefix("gcVideo:") ? self?.makeVideoControl(source: element.style.image) : nil
        }
        screen.layers = { [weak self] element in
            let source = element.style.image
            if source.hasPrefix(GroupCallLottieLayer.prefix) { return GroupCallLottieLayer() }
            return self?.picture(source)?.layer
        }
        screen.images = avatars
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self] in self?.publish($0) }
        screen.onStateUpdate = { [weak self] in
            guard let self, let window = activeWindow, let view = originView, view.window === window else { return }
            view.dispatch("playerControlsLayout")
        }
        screen.insets = NSEdgeInsets()
        screen._frameRect = CGRect(origin: .zero, size: window?.frame.size ?? .zero)
        screen.loadViewIfNeeded()
        if let view = screen.platformView {
            originView = view
            view.overlayEffects = { [weak self] name, size in
                guard let self, name.hasPrefix("effect:"), let fileId = Int64(name.dropFirst("effect:".count)), let originView else { return nil }
                return FeatureSceneEffectsHooks.reactionOverlay(fileId, size: size, over: originView, context: call.accountContext)
            }
            if window == nil { window = view.window as? CallWindow }
            startIfNeeded()
        }
    }

    public func observe(_ read: LoomReadRequest, _ request: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case let .room(messages):
            newestMessages = messages
            activeSubscribers += 1
            startIfNeeded()
            let disposable = (publishedRoom.get() |> deliverOnMainQueue).start(next: { value in
                if let value { emit(LoomAppDataUpdate(value)) }
            })
            return { [weak self] in
                disposable.dispose()
                guard let self else { return }
                activeSubscribers = max(0, activeSubscribers - 1)
                if activeSubscribers == 0 { stop() }
            }
        case .roomLevels:
            return publishedLevels.signal().start(next: { emit(LoomAppDataUpdate($0)) }).dispose
        case .roomConnection:
            var revision = 0
            return combineLatest(queue: .mainQueue(), call.state, call.isMuted, call.canBeRemoved).start(next: { [weak self] state, _, canBeRemoved in
                revision += 1
                emit(LoomAppDataUpdate(LoomAppData.groupCallConnection(revision: revision, networkState: state.networkState == .connected ? "connected" : "connecting",
                    scheduled: state.scheduleTimestamp != nil, canBeRemoved: canBeRemoved, disableSounds: self?.disableSounds ?? true)))
            }).dispose
        default: return nil
        }
    }

    public func perform(_ action: LoomActionRequest, _ request: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        func peer(_ id: String) -> EnginePeer.Id? { Int64(id).map { EnginePeer.Id($0) } }
        switch action.fields {
        case let .roomLeave(terminate): _ = call.sharedContext.endGroupCall(terminate: terminate).start()
        case .roomToggleSpeaker:
            if let value = facts?.isMuted { sharing?.updateDefaultMuted(!value) }
            call.toggleIsMuted()
        case let .roomRaiseHand(raised): raised ? call.raiseHand() : call.lowerHand()
        case .roomStartVoiceChat: call.startScheduled()
        case .roomStopRecording: call.setShouldBeRecording(false, title: nil, videoOrientation: nil)
        case let .roomInvitePeer(id): peer(id).map { _ = call.invitePeer($0) }
        case let .roomMutePeer(id, muted): peer(id).map { _ = call.updateMuteState(peerId: $0, isMuted: muted) }
        case let .roomSetVolume(id, volume, final): peer(id).map { call.setVolume(peerId: $0, volume: Int32(volume), sync: final) }
        case let .roomRemoveFromCall(id), let .roomDiscardInvite(id): peer(id).map(call.kickPeer)
        case let .roomSendMessage(text, entities): call.sendMessage(text: text, entities: ChatTextRecords.messageEntities(text, .list(entities)), paidStars: nil)
        case .roomLoadMore: call.loadMore()
        case let .roomSendStripReaction(reaction, from):
            guard case let .record(reaction) = reaction else { break }
            let rect = from.asList?.compactMap(\.asDouble) ?? []
            let place = rect.count == 4 ? CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]) : nil
            let item = reaction["emoji"]?.asString.map(UpdateMessageReaction.builtin) ?? reaction["fileId"]?.asString.flatMap(Int64.init).map { .custom(fileId: $0, file: nil) }
            if let item { DispatchQueue.main.async { [weak self] in self?.send(item, from: place) } }
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ request: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case let .roomToggleReminder(subscribe) = write.fields { request.complete(call.toggleScheduledSubscription(subscribe)); return true }
        guard case let .roomRemoveParticipant(id) = write.fields else { return false }
        guard let chat = call.peerId, let member = Int64(id).map({ EnginePeer.Id($0) }) else { request.fail("peer"); return true }
        let remove = chat.namespace == Namespaces.Peer.CloudChannel
            ? call.accountContext.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: chat, memberId: member, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0))
            : call.engine.peers.removePeerMember(peerId: chat, memberId: member)
        request.complete(remove)
        return true
    }

    private func publish(_ value: Value) {
        guard let command = value.asList, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "requestVideo": videoRequests.set((args.first?.asList ?? []).compactMap(GroupCallVideoRequest.init))
        case "inviteMembers": inviteMembers()
        case "cancelShareVideo": call.disableVideo()
        case "cancelShareScreencast": call.disableScreencast()
        case "openSettings": openSettings(anchorID: args.first?.asString)
        case "toggleWindowFullScreen":
            guard let window = activeWindow else { return }
            window.isPinned = false
            window.toggleFullScreen(nil)
            publish()
        case "zoomWindow": activeWindow?.performZoom(nil)
        case "setWindowPinned":
            guard let window = activeWindow else { return }
            window.isPinned = args.first?.isTruthy ?? false
            publish()
        case "shareVideo": shareSource(.video, takeFirst: args.first?.isTruthy ?? false)
        case "hideSharePicker": sharing?.orderOut()
        case "shareScreencast": shareSource(.screencast, takeFirst: args.first?.isTruthy ?? false)
        case "shareInviteLinks": shareInviteLinks()
        case "updateSharing": statusBar?.update(args)
        case "playSound":
            if let sound = args.first?.asString { SoundEffectPlay.play(engine: call.accountContext.engine, name: sound) }
        case "showPeerMenu":
            if args.count == 2, let id = args[0].asString.flatMap(Int64.init).map({ EnginePeer.Id($0) }) { showPeerMenu(id, rows: args[1]) }
        case "openPeerInfo":
            guard let id = args.first?.asString.flatMap(Int64.init).map({ EnginePeer.Id($0) }), let window = activeWindow,
                  !callActionBlockedByPasscodeLock(call.sharedContext.lockState, window) else { return }
            let accountContext = call.accountContext
            guard !accountContext.isExternal || (AppActions.perform(.groupCallIsExternalChatOpen, accountContext) ?? false) else { return }
            accountContext.openProfile(id)
            accountContext.window.orderFrontRegardless()
        case "shareLink":
            guard args.count == 2, let link = args[0].asString, !isStopped, let window = activeWindow,
                  !callActionBlockedByPasscodeLock(call.sharedContext.lockState, window) else { return }
            let peerIds = Set((args[1].asList ?? []).compactMap { $0.asString.flatMap(Int64.init).map { EnginePeer.Id($0) } })
            LoomScreens.present("share.modal", context: call.accountContext, state: ["link": .string(link)], native: ["presentation": darkAppearance, "defaultSelectedIds": peerIds], window: window)
        case "openMicrophoneSettings": Platform.current.workspace.openSettings(.microphone)
        case "composerOpened":
            isComposerOpen = true
            loadReactions()
            DispatchQueue.main.async { [weak self] in if self?.isComposerOpen == true { _ = self?.originView?.handleTaking("focusMessageInput", []) } }
        case "composerClosed":
            isComposerOpen = false
            reactionsDisposable.set(nil)
            reactionStripReady = false
            reactionRevealSource = nil
            messageEmojiPicker?.closePopover()
            messageEmojiPicker = nil
            publish()
            DispatchQueue.main.async { [weak self] in
                guard let self, !isComposerOpen, let view = originView, view.pageRect(id: "reactions-list") == nil else { return }
                view.childDocuments[Self.reactionStripId] = nil
            }
        case "openReactionPicker": openReactionPicker()
        case "openMessageEmoji": openMessageEmoji()
        case "openMessageLink":
            guard args.count == 2, let id = args[0].asString.flatMap(Int.init), let location = args[1].asString.flatMap(Int.init),
                  let message = facts?.messages.suffix(newestMessages).last(where: { $0.stableId == id }),
                  let link = call.accountContext.link(in: message.text, message.entities, at: location),
                  let window = activeWindow, !callActionBlockedByPasscodeLock(call.sharedContext.lockState, window) else { return }
            LinkHooks.openLink(link)
        default: break
        }
    }

    private func picture(_ source: String) -> GroupCallVideoRenderer? {
        let parts = source.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "gcVideo" else { return nil }
        return videos.first { $0.shown.endpointId == parts[2] && $0.shown.mode.rawValue == parts[1] }?.picture
    }

    private func makeVideoControl(source: String) -> LoomNativeControl? {
        guard let renderer = picture(source), renderer.isNative else { return nil }
        renderer.observeOcclusion(of: activeWindow)
#if canImport(AppKit) && !LOOM_PORTABLE
        let container = LoomNativeContainer.wrapping(renderer)
        container.view.layer?.zPosition = -1
        return container
#else
        renderer.nativeHost.hostView?.layer?.zPosition = -1
        return renderer
#endif
    }

    private func use(_ reactions: AvailableReactions?) {
        guard availableReactions != reactions else { return }
        availableReactions = reactions
        reactionFiles = Dictionary((reactions?.reactions ?? []).flatMap { reaction in
            [reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse(), reaction.aroundAnimation?._parse()].compactMap { $0 }
        }.map { ($0.fileId.id, $0) }, uniquingKeysWith: { first, _ in first })
        updateEmojiFrames(facts?.messages ?? [])
        publish()
    }

    private func loadReactions() {
        guard let window = activeWindow else { return }
        let context = call.accountContext
        let cell = (try? LoomScreenRegistry.entry(Self.reactionStripId)?.source.bundledDocument())?.meta["cellStride"]?.asDouble ?? 0
        let top = call.engine.data.get(
            TelegramEngine.EngineData.Item.OrderedLists.ListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions),
            TelegramEngine.EngineData.Item.Peer.Peer(id: call.account.peerId)
        ) |> map { ($0.0.compactMap { $0.contents.get(RecentReactionItem.self) }, $0.1?._asPeer().isPremium == true) }
        reactionsDisposable.set((combineLatest(queue: .mainQueue(), call.engine.stickers.availableReactions(), top) |> take(1)).start(next: { [weak self, weak window] known, top in
            guard let self, window != nil else { return }
            use(known)
            let enabled = (availableReactions?.reactions ?? []).filter(\.isEnabled)
            offered = top.0.isEmpty ? enabled.compactMap { if case let .builtin(emoji) = $0.value { RecentReactionItem(.builtin(emoji)) } else { nil } } : top.0
            let rows: [Value] = offered.map {
                switch $0.content {
                case let .builtin(emoji): ["kind": "builtin", "emoji": .string(emoji)]
                case .custom: ["kind": "custom"]
                case .stars: ["kind": "stars"]
                }
            }
            let enabledRows: [Value] = enabled.map { if case let .builtin(emoji) = $0.value { ["builtin": true, "emoji": .string(emoji)] } else { ["builtin": false] } }
            _ = originView?.handleTaking("reactionsOffered", [.list(rows), .list(enabledRows), .bool(top.1), .double(cell)])
            guard isComposerOpen, let view = originView, case let .record(strip)? = view.value(of: "reactionStrip") else { return }
            let available: [ContextReaction] = (strip["picks"]?.asList ?? []).compactMap { pick in
                guard case let .record(pick) = pick, let row = pick["row"]?.asInt, self.offered.indices.contains(row) else { return nil }
                switch self.offered[row].content {
                case let .builtin(emoji):
                    return enabled.first { $0.value == .builtin(emoji) }.map { .builtin(value: $0.value, staticFile: $0.staticIcon._parse(), selectFile: $0.selectAnimation._parse(), appearFile: $0.appearAnimation._parse(), isSelected: false) }
                case let .custom(file):
                    let parsed = file._parse()
                    return .custom(value: .custom(parsed.fileId.id), fileId: parsed.fileId.id, parsed, isSelected: false)
                case .stars: return nil
                }
            }
            guard !available.isEmpty else { return }
            let report: (String, [Value]) -> Void = { [weak self] name, arguments in
                if name == "add" { _ = self?.originView?.handleTaking("reactionStripAdd", arguments) }
                else if name == "expand" { _ = self?.originView?.handleTaking("reactionStripExpand", []) }
            }
            let revealSource: (StickerFrameSource) -> Void = { [weak self] in self?.reactionRevealSource = $0 }
            guard let child = LoomScreens.childDocument(Self.reactionStripId, account: context, native: ["reactions": available, "onEvent": report, "revealSource": revealSource]) else { return }
            view.childDocuments[Self.reactionStripId] = child
            reactionStripReady = true
            publish()
        }))
    }

    private func send(_ item: UpdateMessageReaction, from place: CGRect?) {
        let known = (availableReactions?.reactions ?? []).first { $0.value == item.reaction }
        var (id, text) = (known.map { $0.centerAnimation?._parse() ?? $0.selectAnimation._parse() }?.fileId.id, known?.title)
        if known == nil, case let .custom(fileId, file) = item {
            let kept = offered.lazy.compactMap { if case let .custom(file) = $0.content, file.fileId.id == fileId { file._parse() } else { nil } }.first
            (id, text) = (fileId, (file ?? kept)?.attributes.lazy.compactMap { if case let .CustomEmoji(_, _, alt, _) = $0 { alt } else { nil } }.first)
        }
        guard let id, let text else { return }
        let from: Value = place.map { originView?.convert($0, from: nil) ?? $0 }.map { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) } ?? .null
        _ = originView?.handleTaking("reactionSent", [.string(String(id)), from, known?.aroundAnimation.map { .string(String($0._parse().fileId.id)) } ?? .null, .bool(known == nil)])
        call.sendMessage(text: text, entities: [MessageTextEntity(range: 0 ..< text.utf16.count, type: .CustomEmoji(stickerPack: nil, fileId: id))], paidStars: nil)
    }

    private func startIfNeeded() {
        guard !isStarted, !isStopped, originView != nil, activeSubscribers > 0 else { return }
        isStarted = true
        let isVisible: Signal<Bool, NoError> = activeWindow.map { $0.unoccluded |> distinctUntilChanged } ?? .single(true)
        setupCaptions()
        actions.add((call.accountContext.reactions.stateValue |> deliverOnMainQueue).start(next: { [weak self] in self?.use($0) }))
        actions.add((isVisible |> deliverOnMainQueue).start(next: { [weak self] visible in
            guard let self else { return }
            captions?.setSuspended(!visible)
            call.setSuspendVideoChannelRequests(!visible)
            if let window = activeWindow, windowShown != window.isVisible {
                windowShown = window.isVisible
                publish()
            }
        }))
        followInvitations()
        followState(isVisible: isVisible, isFullScreen: activeWindow?.fullScreen ?? .single(false))
        followVideos()
        setupPushToTalk()
        setupPermissions()
        statusBar = GroupCallStatusBar(sharedContext: call.sharedContext) { [weak self] in _ = self?.originView?.handleTaking("sharingMenu", [.string($0)]) }
        setupWindowHandlers()
    }

    private func stop() {
        guard !isStopped else { return }
        isStopped = true
        _ = invitationFailures.take()
        call.setSuspendVideoChannelRequests(true)
        actions.dispose()
        captions?.setEnabled(false)
        captions = nil
        sharing?.orderOut()
        statusBar = nil
        messageEmojiPicker?.closePopover()
        messageEmojiPicker = nil
        frames.removeAll()
        reactionFiles.removeAll()
        pushToTalk = nil
        if pushToTalkIsActive { call.setIsMuted(action: .muted(isPushToTalkActive: false)) }
        displayAwake.hold(false)
        window?.removeAllHandlers(for: self)
    }

    private func followVideos() {
        func stopping(_ notice: String, _ stop: @escaping (GroupCallSession) -> () -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                call.toggleVideoFailed(failed: true)
                stop(call)()
                _ = originView?.handleTaking("notice", [.string(notice)])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.call.toggleVideoFailed(failed: false) }
            }
        }
        call.mustStopVideo = stopping("videoFailed", GroupCallSession.disableVideo)
        call.mustStopSharing = stopping("screencastFailed", GroupCallSession.disableScreencast)
        let tick: Signal<Bool, NoError> = (.single(true) |> then(.single(true) |> delay(1, queue: .mainQueue()))) |> restart
        actions.add(combineLatest(queue: .mainQueue(), call.members, videoRequests.get(), tick).start(next: { [weak self] members, requests, _ in
            self?.show(requests)
            self?.call.setRequestedVideoList(items: requests.compactMap { $0.channel(in: members?.participants ?? []) })
        }))
    }

    private func show(_ requests: [GroupCallVideoRequest]) {
        var kept = videos.filter { video in requests.contains { $0.endpointId == video.shown.endpointId } }
        for request in requests {
            for mode in request.modes where !kept.contains(where: { $0.shown.endpointId == request.endpointId && $0.shown.mode == mode }) {
                guard let view = call.makeVideoView(endpointId: request.endpointId, videoMode: request.isLocal && request.isScreencast ? .screencast : .video) else { continue }
                view.setVideoContentMode(mode == .main ? .resizeAspect : .resizeAspectFill)
                let picture = GroupCallVideoRenderer(videoView: view)
                kept.append((GroupCallActiveVideo(endpointId: request.endpointId, mode: mode, order: nextVideoOrder, isMirrored: picture.isMirrored, isNative: picture.isNative), picture))
                nextVideoOrder += 1
                picture.onMirrored = { [weak self, weak picture] isMirrored in
                    guard let self, let index = videos.firstIndex(where: { $0.picture === picture }) else { return }
                    videos[index].shown.isMirrored = isMirrored
                }
            }
        }
        if kept.map(\.shown) != videos.map(\.shown) { videos = kept }
    }

    private func followInvitations() {
        actions.add((call.inviteLinks |> deliverOnMainQueue).start(next: { [weak self] in self?.invitationLink = $0?.listenerLink }))
        actions.add((call.invitationErrors |> deliverOnMainQueue).start(next: { [weak self] error in
            guard let self, !isStopped else { return }
            guard case let .privacy(peer?) = error else { _ = originView?.handleTaking("notice", [.string("unknownError")]); return }
            invitationFailures.append(peer)
            invitationFailureDisposable.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in
                guard let self, !isStopped else { return }
                let peers = invitationFailures.take()
                guard !peers.isEmpty else { return }
                _ = originView?.handleTaking("invitationsRestricted", [
                    .list(peers.map { .record(["id": .string("\($0.id.toInt64())"), "name": .string($0._asPeer().compactDisplayTitle)]) }),
                    .string(invitationLink ?? ""),
                ])
            }))
        }))
    }

    private func followState(isVisible: Signal<Bool, NoError>, isFullScreen: Signal<Bool, NoError>) {
        let engine = call.engine
        let messages = .single([]) |> then(call.messagesState |> map(\.messages)) |> distinctUntilChanged

        let ownLevel = combineLatest(isVisible, (.single(Float(0)) |> then(call.myAudioLevel)))
            |> map { $0 ? $1 : 0 } |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) } |> distinctUntilChanged |> deliverOnMainQueue
        let levels = combineLatest(isVisible, call.audioLevels)
            |> map { visible, values -> [EnginePeer.Id: Float] in visible ? Dictionary(values.map { ($0.0, $0.2) }, uniquingKeysWith: { _, last in last }) : [:] }
            |> mapToThrottled { .single($0) |> delay(0.1, queue: .mainQueue()) } |> deliverOnMainQueue
        actions.add(combineLatest(queue: .mainQueue(), ownLevel, levels).start(next: { [publishedLevels] own, others in
            let peers = Dictionary(uniqueKeysWithValues: others.map { ("\($0.key.toInt64())", Value.double(Double($0.value))) })
            publishedLevels.putNext(LoomAppData.groupCallLevels(own: Double(own), peers: LoomRecord(peers)))
        }))

        let invited: Signal<[(EnginePeer, PresentationGroupCallInvitedPeer)], NoError> = call.invitedPeers |> mapToSignal { invited in
            engine.data.get(EngineDataMap(invited.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.id) })) |> map { peers in invited.compactMap { item in peers[item.id].flatMap { $0 }.map { ($0, item) } } }
        }
        let account: Signal<(EnginePeer, String?), NoError> = call.joinAsPeerIdValue |> mapToSignal { id in
            engine.loomProfileView(peerId: id) |> mapToSignal { view -> Signal<(EnginePeer, String?), NoError> in
                guard let peer = peerViewMainPeer(view) else { return .complete() }
                return .single((EnginePeer(peer), (view.cachedData as? CachedChannelData)?.about ?? (view.cachedData as? CachedUserData)?.about))
            }
        }
        let chat: Signal<EngineRawPeerView?, NoError> = call.peerId.map { engine.loomProfileView(peerId: $0) |> map(Optional.init) } ?? .single(nil)
        let screen = combineLatest(queue: .mainQueue(), isFullScreen, shownVideos.get(), messages, call.e2eEncryptionKeyHash)
        let facts = combineLatest(queue: .mainQueue(), call.state, call.isMuted, call.members, invited, call.summaryState, chat, account, screen) |> map { state, isMuted, members, invited, summary, chat, account, screen in
            GroupCallFacts(
                state: state, isMuted: isMuted, members: members, invited: invited.map { ($0.0, $0.1.state) }, summary: summary,
                chatPeer: chat.flatMap { peerViewMainPeer($0).map(EnginePeer.init) }, account: account, activeVideos: screen.1,
                encryptionKeyEmoji: screen.3.map { callKeyEmoji(Data($0.prefix(32))) } ?? [],
                messages: screen.2, windowIsFullscreen: screen.0
            )
        }
        actions.add((facts |> deliverOnMainQueue).start(next: { [weak self] facts in
            guard let self else { return }
            displayAwake.hold(true)
            avatars.update(facts.peers)
            updateEmojiFrames(facts.messages)
            captions?.setSpeakers(Dictionary(facts.participants.compactMap { peer, value in value.ssrc.map { ($0, peer.id) } }, uniquingKeysWith: { _, last in last }))
            factsPromise.set(.single(facts))
            self.facts = facts
            publish()
        }))
    }

    private func publish() {
        guard let facts else { return }
        let configuration = call.configuration
        var record = facts.record
        record["windowPinned"] = .bool(activeWindow?.isPinned == true)
        record["windowShown"] = .bool(windowShown)
        record["reactionsReady"] = .bool(reactionStripReady)
        record["emojiFrames"] = .record(Dictionary(uniqueKeysWithValues: frames.map { (String($0.key), .string($0.value.key)) }))
        record["captions"] = Self.captionRecords(captionsState)
        record["captionStatus"] = Self.captionStatus(captionsState)
        record["hasChat"] = .bool(call.peerId != nil)
        record["callStartedAt"] = .double(openedAt)
        record["videoLimit"] = .int((configuration.data?["groupcall_video_participants_max"] as? Double).flatMap(Int.init(exactly:)) ?? 30)
        record["conferenceLimit"] = .int(Int(configuration.getGeneralValue("conference_call_size_limit", orElse: 10)))
        record["messageLimit"] = .int(Int(configuration.getGeneralValue("group_call_message_length_limit", orElse: 128)))
        record["messages"] = .list(facts.messages.suffix(newestMessages).map { GroupCallFacts.messageRecord($0) })
        publishedRoom.set(.record(record))
    }

    private func setupCaptions() {
        guard CallCaptionsService.isAvailable, !call.isStream else { return }
        let captions = CallCaptionsSession(account: call.account, peerId: call.peerId) { [weak call] in call?.setIncomingAudioHandler($0) }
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

    static func captionRecords(_ state: CallCaptionsState) -> Value {
        .list(state.lines.map { .record(["speaker": .int(Int($0.speaker)), "text": .string($0.text)]) })
    }

    static func captionStatus(_ state: CallCaptionsState) -> Value {
        switch state.status {
        case .off: "off"
        case .downloading: "downloading"
        case .preparing: "preparing"
        case .active: "active"
        case .unavailable: "unavailable"
        case .failed: "failed"
        }
    }

    private func setupPushToTalk() {
        guard !call.isStream, let window = activeWindow else { return }
        pushToTalk = PushToTalk(settings: voiceCallSettings(call.sharedContext.accountManager),
            monitor: KeyboardGlobalHandler(mode: .global),
            spaceMonitor: KeyboardGlobalHandler(mode: .local(window, isTyping: { [weak window] in window?.isEditingText == true })))
        actions.add(combineLatest(queue: .mainQueue(), call.state, call.isMuted).start(next: { [weak self] state, isMuted in
            self?.pushToTalk?.update = { [weak self] event in
                guard let self else { return }
                let transition = pushToTalkTransition(event, isConnected: state.networkState == .connected, isMuted: isMuted, canUnmute: state.muteState?.canUnmute, isActive: pushToTalkIsActive)
                if let action = transition.action { call.setIsMuted(action: action) }
                pushToTalkIsActive = transition.isActive
            }
        }))
    }

    private func setupPermissions() {
        call.permissions = { [weak self] action, completion in
            guard !action.isEffectivelyMuted else {
                self?.requestPermissionDisposable.set(nil)
                completion(true)
                return
            }
            if !hasMicrophone() {
                _ = self?.originView?.handleTaking("microphoneMissing", [])
                if Platform.current.captureDevices.microphones.isEmpty { completion(false); return }
            }
            if Platform.current.capturePermissions.status(of: .audio) == .granted { completion(true); return }
            self?.requestPermissionDisposable.set(requestMicrophonePermission().start(next: { [weak self] isGranted in
                completion(action.startsSpeaking(whenAnswered: isGranted))
                if !isGranted { _ = self?.originView?.handleTaking("microphoneDenied", []) }
            }))
        }
    }

    private func setupWindowHandlers() {
        guard let window = activeWindow else { return }
        let onPointer: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] _ in
            self?.originView?.dispatch("playerControlsPointerMoved")
            return .rejected
        }
        window.set(.mouseMoved, with: self, priority: .modal, onPointer)
        window.set(.mouseExited, with: self, priority: .modal, onPointer)
        window.set(.mouseUp, with: self, priority: .modal) { [weak self] event in
            guard let self, event.clickCount == 2, let view = originView, let location = activeWindow?.contentPoint(of: event) else { return .rejected }
            view.dispatch("titleBarDoubleClicked", [.double(location.x), .double(location.y)])
            return .rejected
        }
        for (command, event, taken) in [("toggle_camera", "toggleCamera", false), ("toggle_screen", "toggleScreen", true)] {
            window.set(shortcut: command, with: self, priority: .modal) { [weak self] _ in
                self?.originView?.handleTaking(event, []) == true && taken ? .invoked : .invokeNext
            }
        }
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in self?.originView?.handleTaking("escape", []) == true ? .invoked : .invokeNext }
        window.set(responder: { [weak self] in
            guard let self else { return nil }
            _ = originView?.handleTaking("typingStarted", [])
            return originView?.textInputResponder(id: "message-input")
        }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func pointerState(for elementID: String) -> Value {
        guard let window = activeWindow else { return .null }
        let inside: Bool? = if !elementID.isEmpty, let view = originView, view.window === window, let rect = view.pageRect(id: elementID) {
            { let location = view.convert(window.pointerLocation, from: nil); return view.bounds.contains(location) && rect.contains(location) }()
        } else { nil }
        return .record(["inside": inside.map(Value.bool) ?? .null, "keyWindow": .bool(window.isKeyWindow), "menuOpen": .bool(LoomMenuPresenter.isShown)])
    }

    private func openSettings(anchorID: String? = nil) {
        guard let window = activeWindow else { return }
        let morphSource: (() -> AnyObject?)? = anchorID.flatMap { id in originView.map { view in { [weak view] in view?.interactionView(id: id) } } }
        LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { GroupCallSettingsInput.open(call: call, captions: captions, facts: factsPromise.get(), window: window) }
    }

    private func shareSource(_ mode: VideoSourceMacMode, takeFirst: Bool) {
        guard let facts, let window = activeWindow else { return }
        let sharedContext = call.sharedContext
        let select: (DesktopCaptureSelection) -> Void = { [weak self] source in
            if source.isScreencast { self?.call.requestScreencast(deviceId: source.deviceIdKey()) }
            else { self?.call.requestVideo(deviceId: source.deviceIdKey()) }
            _ = self?.originView?.handleTaking("sourcePicked", [])
        }
        if takeFirst {
            switch mode {
            case .video:
                let devicesContext = sharedContext.callHost.devicesContext
                let deviceId = devicesContext.currentCameraId
                actions.add((devicesContext.signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] devices in
                    if let device = GroupCallCamera.withoutPicker(saved: DeviceSettings.defaultVideoShare(), chosen: deviceId, among: devices.camera) {
                        select(.camera(CameraCaptureDevice(device)))
                    } else {
                        _ = self?.originView?.handleTaking("notice", ["noCamera"])
                    }
                }))
            case .screencast:
                let (screens, windows) = DesktopCaptureSources().lists()
                let target = DeviceSettings.defaultScreenShare()
                if let first = screens.first(where: { $0.key == target }) ?? windows.first(where: { $0.key == target }) ?? screens.first { select(.desktop(first)) }
            }
            return
        }
        if let sharing, sharing.mode == mode { return sharing.orderFront() }
        sharing?.orderOut()
        let picker = presentDesktopCapturerWindow(mode: mode, select: { [weak self] source, wantsToSpeak in
            guard let self, let isMuted = self.facts?.isMuted else { return }
            for step in GroupCallSharingStep.steps(wantsToSpeak: wantsToSpeak, isMuted: isMuted) {
                switch step {
                case .mute: call.setIsMuted(action: .muted(isPushToTalkActive: false))
                case .share: source.deliver(to: select)
                case .unmute: call.toggleIsMuted()
                }
            }
        }, devices: sharedContext.callHost.devicesContext, microIsOff: facts.isMuted, context: call.accountContext)
        sharing = picker
        picker?.matchLevel(of: window)
        if picker == nil && mode == .video { _ = originView?.handleTaking("notice", [.string("noCamera")]) }
    }

    private func inviteMembers() {
        guard let window = activeWindow, !callActionBlockedByPasscodeLock(call.sharedContext.lockState, window) else { return }
        actions.add(GroupCallAddmembers(call, window: window).start(next: { [weak self, weak window] peerIds, isVideo in
            guard let self, window != nil else { return }
            let ids = conferenceInvitationPeerIds(peerIds), people = call.guests.called(among: ids) { $0.namespace == Namespaces.Peer.CloudUser }
            let invited = people.filter { self.call.invitePeer($0, isVideo: isVideo) }.count
            _ = originView?.handleTaking("membersInvited", [.bool(call.isConference), .int(ids.count), .int(invited), .bool(call.audience == .channel)])
        }))
    }

    private func shareInviteLinks() {
        guard let window = activeWindow, !callActionBlockedByPasscodeLock(call.sharedContext.lockState, window) else { return }
        let context = call.accountContext
        _ = (combineLatest(queue: .mainQueue(), call.callInfo, call.inviteLinks) |> take(1)).startStandalone(next: { [weak window] info, links in
            guard let info, let links, let window, !callActionBlockedByPasscodeLock(context.sharedContext.lockState, window) else { return }
            presentGroupInviteLinkModal(context: context, link: links.listenerLink, info: info, shareMode: true, presentation: darkAppearance, analyticsScreen: AnalyticsScreen(rawValue: "group_call.share_link"), for: window)
        })
    }

    private func showPeerMenu(_ peerId: EnginePeer.Id, rows: Value) {
        guard let peer = facts?.peer(peerId), let view = originView, let event = view.menuInput ?? Platform.current.input.currentEvent else { return }
        let context = call.accountContext
        let items = LoomMenuHost.items(rows, custom: { _ in [GroupCallAvatarMenuItem(peer._asPeer(), context: context)] }) { [weak self] id in
            _ = self?.originView?.handleTaking("peerMenuPicked", [id, .string("\(peerId.toInt64())")])
        }
        guard !items.isEmpty else { return }
        LoomMenuHost.present(items, event: event, for: view, presentation: darkAppearance.colors)
    }

    private func openMessageEmoji() {
        guard let view = originView, let input = LoomRichInputControl.find(in: view, id: "message-input") else { return }
        if messageEmojiPicker == nil {
            guard let controller = LoomScreens.controller("entertainment.emojies", context: call.accountContext, state: ["input": true], native: ["presentation": darkAppearance]) as? LoomScreenController else { return }
            controller.onResult = { [weak input, weak controller] value in
                if case let .record(record) = value, let file = controller?.stickerFiles.file(record["file"]?.text ?? "") {
                    input?.insert(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
                } else if let text = value.asString { input?.insert(Updated_ChatTextInputState(string: text)) }
            }
            messageEmojiPicker = controller
        }
        if let picker = messageEmojiPicker { LoomPopovers.show(picker, in: view, element: "message-emoji-btn", isStatic: true) }
    }

    private func updateEmojiFrames(_ messages: [GroupCallMessagesContext.Message]) {
        let ids = Set(messages.suffix(newestMessages).lazy.flatMap(\.entities).compactMap { entity -> Int64? in
            if case let .CustomEmoji(_, fileId) = entity.type { return fileId }
            return nil
        })
        frames = Dictionary(uniqueKeysWithValues: ids.union(reactionFiles.keys).compactMap { id in
            (frames[id] ?? EmojiFrames.register(fileId: id, file: reactionFiles[id], context: call.accountContext)).map { (id, $0) }
        })
    }

    private func openReactionPicker() {
        guard isComposerOpen, let source = reactionRevealSource, let window = activeWindow else { return }
        let context = call.accountContext
        let close: () -> Void = { [weak self] in _ = self?.originView?.handleTaking("reactionPickerClosed", []) }
        AppActions.perform(.featureShowReactionsWindow, context, (context.peerId, [], { [weak self] sticker, fromRect in
            let parsed = sticker.file._parse()
            let item: UpdateMessageReaction = parsed.stickerText.map { .builtin($0) } ?? .custom(fileId: parsed.fileId.id, file: parsed)
            _ = self?.originView?.handleTaking("reactionPickedFromStrip", [])
            self?.send(item, from: fromRect)
        }, close, darkAppearance, "", window, source))
    }
}
