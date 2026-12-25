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
#if canImport(TgVoipWebrtc)
import TgVoipWebrtc
#endif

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

#if canImport(AppKit)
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
#endif

private final class GroupCallVideoControl: LoomHostProvider {
    private let renderer: GroupCallVideoRenderer
    var nativeHost: LoomHost { renderer.videoView.view }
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

    private static let reactionStripId = "chat.reactions.bar"
    private var reactionStripReady = false
    private var reactionRevealSource: StickerFrameSource?
    private var isComposerOpen = false
    private let reactionsDisposable = MetaDisposable()

    private let factsPromise = Promise<GroupCallFacts>()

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
            return (self?.picture(source) as? GroupCallVideoRenderer)?.layer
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

    override func run(_ name: String, _ args: [Value]) {
        switch name {
        case "openSettings": openSettings(anchorID: args.first?.asString)
        case "toggleWindowFullScreen": toggleWindowFullScreen()
        case "zoomWindow": zoomWindow()
        case "setWindowPinned": setWindowPinned(args.first?.isTruthy ?? false)
        case "shareVideo": shareSource(.video, takeFirst: args.first?.isTruthy ?? false)
        case "hideSharePicker": hideSharePicker()
        case "shareScreencast": shareSource(.screencast, takeFirst: args.first?.isTruthy ?? false)
        case "shareInviteLinks": shareInviteLinks()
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
        default: super.run(name, args)
        }
    }

    func attach(_ view: LoomView) {
        originView = view
#if canImport(AppKit)
        view.overlayEffects = { [weak self] name, size in self?.makeOverlayEffect(name, size: size) }
#endif
        if window == nil { window = view.window as? CallWindow }
        startIfNeeded()
    }

    override var isReady: Bool { originView != nil }
    override var isVisible: Signal<Bool, NoError> { resolvedWindow().map { $0.unoccluded |> distinctUntilChanged } ?? super.isVisible }
    override var isFullScreen: Signal<Bool, NoError> { resolvedWindow()?.fullScreen ?? super.isFullScreen }

    override func makePicture(_ request: GroupCallVideoRequest, _ mode: GroupCallActiveVideo.Mode, beside other: GroupCallPicture?) -> GroupCallPicture? {
        guard let view = data.call.makeVideoView(endpointId: request.endpointId, videoMode: request.isLocal && request.isScreencast ? .screencast : .video) else { return nil }
        view.setVideoContentMode(mode == .main ? .resizeAspect : .resizeAspectFill)
        return GroupCallVideoRenderer(videoView: view)
    }

    func makeVideoControl(source: String) -> LoomNativeControl? {
        guard let renderer = picture(source) as? GroupCallVideoRenderer, renderer.isNative else { return nil }
        renderer.observeOcclusion(of: resolvedWindow())
#if canImport(AppKit)
        let container = LoomNativeContainer.wrapping(GroupCallVideoControl(renderer: renderer))
        container.view.layer?.zPosition = -1
        return container
#else
        let control = GroupCallVideoControl(renderer: renderer)
        control.nativeHost.layer?.zPosition = -1
        return control
#endif
    }

    private func loadReactions() {
#if canImport(AppKit)
        guard let window = resolvedWindow() else { return }
        let context = data.call.accountContext
        let cell = (try? LoomScreenRegistry.entry(Self.reactionStripId)?.source.bundledDocument())?.meta["cellStride"]?.asDouble ?? 0
        reactionsDisposable.set(offerReactions(cell: cell) { [weak self, weak window] in
            guard let self, window != nil, self.isComposerOpen, let view = self.originView else { return }
            let enabled = self.enabledReactions
            let available: [ContextReaction] = self.pickedReactions(view.runtime.value(of: "reactionStrip")).compactMap { item in
                switch item {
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
        })
#endif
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
#if canImport(AppKit)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isComposerOpen, let view = self.originView, view.element(id: "reactions-list") == nil else { return }
            view.childDocuments[Self.reactionStripId] = nil
        }
#endif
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
        actions.add((data.call.accountContext.reactions.stateValue |> deliverOnMainQueue).start(next: { [weak self] in
            self?.use($0)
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
#if canImport(AppKit)
            originView.postsFrameChangedNotifications = true
#endif
            cancelFrameObserver = Hosts.current.observeFrame(of: originView) { [weak self] in if let self, let view = self.originView { resize(view.frame.size) } }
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
        let share: (String, Bool) -> Void = { [weak self] deviceId, isScreencast in
            if isScreencast {
                self?.data.call.requestScreencast(deviceId: deviceId)
            } else {
                self?.data.call.requestVideo(deviceId: deviceId)
            }
            self?.handle("sourcePicked")
        }
        let select: (CallVideoSource) -> Void = { source in
            share(source.deviceIdKey(), (source as? CameraCaptureDevice).map { $0.device.capturesMuxedMedia == true } ?? true)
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
                let screens = DesktopCaptureSource.screens()
                let windows = DesktopCaptureSource.windows()
                let target = FastSettings.defaultScreenShare()
                if let first = screens.first(where: { $0.key == target }) ?? windows.first(where: { $0.key == target }) ?? screens.first {
                    share(first.deviceId, true)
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

    override func inviteMembers() {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        actions.add(GroupCallAddmembers(data, window: window).start(next: { [weak self, weak window] peerIds, isVideo in
            if window != nil { self?.invite(peerIds, isVideo: isVideo) }
        }))
    }

    func shareInviteLinks() {
        guard let window = resolvedWindow(), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let context = data.call.accountContext
        _ = data.call.sharedLink.startStandalone(next: { [weak window] _, state in
            guard let window, !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
            let presentation = TelegramThemeHooks.shared.darkAppearance()
            guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation),
                  let controller = LoomScreens.controller("calls.groupinvitelink", environment: environment, account: context, state: state, native: ["presentation": presentation]) as? LoomScreenModal else { return }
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
              let event = view.menuInput ?? Platform.current.input.currentEvent else { return }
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
        LinkHooks.shared.openLink(link)
    }

    func openReactionPicker() {
        guard isComposerOpen, let source = reactionRevealSource, let window = resolvedWindow() else { return }
        let context = data.call.accountContext
        let close: () -> Void = { [weak self] in self?.handle("reactionPickerClosed") }
        AppActions.perform(.groupCallShowReactionsWindow, context, (context.peerId, { [weak self] sticker, fromRect in
            let parsed = sticker.file._parse()
            let item: UpdateMessageReaction = parsed.stickerText.map { .builtin($0) } ?? .custom(fileId: parsed.fileId.id, file: parsed)
            self?.handle("reactionPickedFromStrip")
            self?.send(item, from: fromRect)
        }, close, TelegramThemeHooks.shared.darkAppearance(), "", window, source))
    }

    override func place(_ rect: CGRect) -> CGRect { originView?.convert(rect, from: nil) ?? rect }

#if canImport(AppKit)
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
#endif
}

enum CallAsk {
    static func register() { LoomAsk.palettes["call"] = { TelegramThemeHooks.shared.darkAppearance() } }
}
