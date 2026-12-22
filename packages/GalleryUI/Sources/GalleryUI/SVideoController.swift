import InputDataUI
import LoomUI
import AVFoundation
import Strings
import Cocoa
import LoomAppKit; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import Postbox
import RangeSet
import IOKit.pwr_mgt
import LoomCore
import MediaPlayerCore
import TelegramMedia
import TelegramTheme
import TelegramContext
import TelegramMediaImages
import InAppSettings


private func makePlayer(engine: TelegramEngine, reference: FileMediaReference, isProtected: Bool) -> (UniversalVideoContentView & NSView) {
    let account = engine.account
    if isHLSVideo(file: reference.media), let hlsPlayer = HLSVideoNativeContentView(engine: engine, userLocation: reference.userLocation, fileReference: reference, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, initialQuality: FastSettings.videoQuality) {
        return hlsPlayer
    }
    if shouldUseChunkedVideoPlayer(file: reference.media) {
        return ChunkedNativeMediaPlayer(postbox: account.postbox, reference: reference, preventsCapture: isProtected)
    }
    return NativeMediaPlayer(postbox: account.postbox, reference: reference)
}

private final class ReleasedVideoContentView: View, UniversalVideoContentView {
    let duration: Double
    private let placeholderStatus: MediaPlayerStatus

    init(timestamp: Double, duration: Double) {
        self.duration = duration
        self.placeholderStatus = MediaPlayerStatus(generationTimestamp: 0, duration: duration, dimensions: CGSize(), timestamp: timestamp, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, seekId: 0, status: .paused)
        super.init(frame: NSZeroRect)
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var status: Signal<MediaPlayerStatus, NoError> { .single(placeholderStatus) }
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { .single(nil) }
    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {}
    func play() {}
    func pause() {}
    func togglePlayPause() {}
    func setVolume(_ value: Float) {}
    func seek(_ timestamp: Double) {}
    func seek(_ timestamp: Double, play: Bool) {}
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {}
    func setBaseRate(_ baseRate: Double) {}
    func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {}
}

public enum SVideoStyle {
    case regular, pictureInPicture
}

public final class SVideoController: NSObject {
    private var loadedView: SVideoView?
    private var window: Window? { loadedView?.window as? Window }
    var isLoaded: Bool { loadedView != nil }

    public var view: SVideoView {
        if let loadedView { return loadedView }
        let surface = initializer()
        surface.wantsLayer = true
        loadedView = surface
        connectPlayer()
        return surface
    }

    private func initializer() -> SVideoView {
        mediaPlayer = makePlayer(engine: context.engine, reference: reference, isProtected: isProtected)
        return SVideoView(frame: .zero, mediaPlayer: mediaPlayer, context: context)
    }

    public var style: SVideoStyle = .regular
    private var fullScreenWindow: Window?
    private var fullScreenRestoreState: (rect: NSRect, view: NSView)?
    public private(set) var mediaPlayer: (UniversalVideoContentView & NSView)!
    private let playerStatus = Promise<MediaPlayerStatus>()
    private let playerBufferingStatus = Promise<(RangeSet<Int64>, Int64)?>()
    public private(set) var isPlayerReleased = false
    private let reference: FileMediaReference
    private let statusDisposable = MetaDisposable()
    private let bufferingDisposable = MetaDisposable()
    private let hideOnIdleDisposable = MetaDisposable()
    private let interactionPolicy = GalleryInteractionPolicy()
    private lazy var overlayIdleDelay = interactionPolicy.decide("videoIdleDelay").asDouble ?? 0
    private var isCursorHidden = false
    private var cursorFocusObservers: [NSObjectProtocol] = []
    private let hideControlsDisposable = MetaDisposable()
    private let account: Account
    private let context: any AccountContextProtocol
    private var pictureInPicture = false
    private var hideControls = ValuePromise(true, ignoreRepeated: true)
    private var controlsIsHidden = false
    public var togglePictureInPictureImpl: ((Bool, SVideoController) -> Void)?
    private var isPaused = true
    private let mediaControls = GalleryHooks.shared.makeMediaPlaybackControl()
    private var mediaControlsActive = false
    private var forceHiddenControls = false
    private var _videoFramePreview: MediaPlayerFramePreview?
    private var frameStepTimestamp: Double?
    private var scrubbingFrame = Promise<MediaPlayerFramePreviewResult?>(nil)
    private var scrubbingFrames = false
    private var scrubbingFrameDisposable: Disposable?
    private var frameStepDisposable: Disposable?
    private let isProtected: Bool
    private let isControlsLimited: Bool
    private let message: Message?
    private let partDisposable = MetaDisposable()
    private let mediaPlaybackStateDisposable = MetaDisposable()
    private var adContext: AdMessagesHistoryContext?
    private let adStateDisposable = MetaDisposable()
    private let nextAdDisposable = MetaDisposable()
    private var displayActivity: NSObjectProtocol?

    private var videoFramePreview: MediaPlayerFramePreview? {
        if let existing = _videoFramePreview { return existing }
        let fileReference: FileMediaReference?
        if let qualityState = view.mediaPlayer.videoQualityState(), !qualityState.available.isEmpty {
            fileReference = HLSVideoContent.minimizedHLSQuality(file: reference)?.file
        } else {
            fileReference = reference
        }
        _videoFramePreview = fileReference.map { MediaPlayerFramePreview(postbox: account.postbox, fileReference: $0) }
        return _videoFramePreview
    }

    public func setMode(_ mode: PictureInPictureControlMode) {
        view.setMode(mode)
    }

    public init(context: any AccountContextProtocol, reference: FileMediaReference, message: Message?, isProtected: Bool = false, isControlsLimited: Bool = false) {
        self.reference = reference
        self.account = context.account
        self.isProtected = isProtected
        self.isControlsLimited = isControlsLimited
        self.message = message
        self.context = context
        super.init()
        func mediaAction(_ action: @escaping (SVideoController) -> Void) -> () -> Bool {
            { [weak self] in
                guard let self, self.mediaControlsActive else { return false }
                action(self)
                return true
            }
        }
        mediaControls?.play = mediaAction { $0.play() }
        mediaControls?.pause = mediaAction { $0.pause() }
        mediaControls?.togglePlayPause = mediaAction { $0.playOrPause() }
    }

    private func activateMediaControls() {
        guard mediaControlsActive else { return }
        mediaControls?.activate()
        mediaControls?.updateControlsAvaiability(nextEnabled: false, prevEnabled: false, seekEnabled: false)
        if let status = view.status {
            mediaControls?.setupNowPlaying(videoTitle: L.chat.listVideo, status: status)
        }
    }

    func deactivateMediaControls() {
        mediaControlsActive = false
        mediaControls?.clearNowPlaying()
    }

    public var status: Signal<MediaPlayerStatus, NoError> { playerStatus.get() }

    public var playbackPosition: (timestamp: Double, duration: Double)? {
        guard isLoaded, let status = view.status else { return nil }
        return (status.timestamp, status.duration)
    }

    private func bind(player: (UniversalVideoContentView & NSView)) {
        playerStatus.set(player.status |> deliverOnMainQueue)
        playerBufferingStatus.set(player.bufferingStatus |> deliverOnMainQueue)
        guard !(player is ReleasedVideoContentView) else { return }
        if let duration = reference.media.duration, duration < 30 {
            player.setActionAtEnd(.loop({ [weak self] in
                Queue.mainQueue().async { self?.updateIdleTimer() }
            }))
        } else {
            player.setActionAtEnd(.action { [weak self, weak player] in
                DispatchQueue.main.async {
                    guard let self, let player, self.mediaPlayer === player else { return }
                    if player.duration < 30 {
                        player.seek(0, play: true)
                    } else {
                        self.isPaused = true
                    }
                    self.hideControls.set(false)
                    self.updateIdleTimer()
                }
            })
        }
    }

    private func swapPlayer(_ player: (UniversalVideoContentView & NSView)) {
        let previous = mediaPlayer
        previous?.pause()
        if isLoaded {
            scrubbingFrame.set(.single(nil))
            _videoFramePreview?.cancelPendingFrames()
            scrubbingFrames = false
            frameStepDisposable?.dispose()
            frameStepDisposable = nil
            frameStepTimestamp = nil
        }
        _videoFramePreview = nil
        mediaPlayer = player
        bind(player: player)
        if isLoaded { view.replace(mediaPlayer: player) }
    }

    @discardableResult
    public func releasePlayer(resumeAt timestamp: Double) -> Bool {
        guard isLoaded, !isPlayerReleased, !pictureInPicture, fullScreenRestoreState == nil else { return false }
        let duration = view.status?.duration ?? mediaPlayer.duration
        isPaused = true
        isPlayerReleased = true
        swapPlayer(ReleasedVideoContentView(timestamp: timestamp, duration: duration))
        return true
    }

    public func restorePlayer(resumeAt timestamp: Double) {
        guard isPlayerReleased else { return }
        isPlayerReleased = false
        let player = makePlayer(engine: context.engine, reference: reference, isProtected: isProtected)
        swapPlayer(player)
        if timestamp > 0 { player.seek(timestamp, play: false) }
    }

    public func play(_ startTime: TimeInterval? = nil) {
        activateMediaControls()
        if let startTime, startTime > 0 {
            view.mediaPlayer.seek(startTime, play: true)
        } else {
            view.mediaPlayer.play()
        }
        isPaused = false
        frameStepTimestamp = nil
        view.hideFrameStepOverlay()
    }

    public func setBaseRate(_ baseRate: Double) {
        mediaPlayer.setBaseRate(baseRate)
        FastSettings.setPlayingVideoRate(baseRate)
        if isLoaded { view.refreshOptions() }
    }

    public func playOrPause() {
        activateMediaControls()
        isPaused.toggle()
        frameStepTimestamp = nil
        if !isPaused { view.hideFrameStepOverlay() }
        mediaPlayer.togglePlayPause()
    }

    public func pause() {
        isPaused = true
        frameStepTimestamp = nil
        mediaPlayer.pause()
    }

    public func play() {
        isPaused = false
        frameStepTimestamp = nil
        play(nil)
    }

    public func didExit() {
        if pictureInPicture { deactivateMediaControls() }
    }

    public func isPlaying() -> Bool { !isPaused }
    public var isPictureInPicture: Bool { pictureInPicture }
    public var isFullscreen: Bool { fullScreenRestoreState != nil }

    private func updateIdleTimer() {
        showCursorIfHidden()
        hideOnIdleDisposable.set((Signal<NoValue, NoError>.complete() |> delay(overlayIdleDelay, queue: Queue.mainQueue())).start(completed: { [weak self] in
            guard let self else { return }
            let hide = self.interactionPolicy.decide("videoIdle", .bool(self.view.isInMenu), .bool(self.view.insideControls), .bool(LoomMenuPresenter.isShown)).isTruthy
            self.hideControls.set(hide)
            if hide { self.hideCursorIfAllowed() }
        }))
    }

    private func hideCursorIfAllowed() {
        guard !isCursorHidden, !pictureInPicture, Platform.current.application.isActive,
              let window = view.window, window.isKeyWindow, let contentView = window.contentView else { return }
        let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard contentView.bounds.contains(point) else { return }
        Platform.current.cursor.hide()
        isCursorHidden = true
    }

    private func showCursorIfHidden() {
        if isCursorHidden {
            Platform.current.cursor.unhide()
            isCursorHidden = false
        }
    }

    private func observeCursorFocus(on window: Window) {
        stopObservingCursorFocus()
        let restore: (Notification) -> Void = { [weak self] _ in
            self?.hideOnIdleDisposable.set(nil)
            self?.showCursorIfHidden()
        }
        let center = NotificationCenter.default
        cursorFocusObservers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: restore),
            center.addObserver(forName: Platform.current.application.notification(.didResignActive), object: nil, queue: .main, using: restore),
        ]
    }

    private func stopObservingCursorFocus() {
        cursorFocusObservers.forEach { NotificationCenter.default.removeObserver($0) }
        cursorFocusObservers = []
    }

    private func updateControlVisibility(_ isMouseUpOrDown: Bool = false) {
        let root = view.superview?.superview
        let facts: Value = .record([
            "rootHidden": root.map { .bool($0.isHidden) } ?? .null,
            "insideVideo": .bool(view._mouseInside()), "insideControls": .bool(view.insideControls),
            "leftDown": .bool((Platform.current.input.pressedMouseButtons & (1 << 0)) != 0), "pip": .bool(view.isInPictureInPicture),
            "fullscreen": .bool(fullScreenWindow != nil), "click": .bool(isMouseUpOrDown),
            "paused": .bool(isPaused), "menu": .bool(LoomMenuPresenter.isShown), "forceHidden": .bool(forceHiddenControls)
        ])
        guard case let .record(visibility) = interactionPolicy.decide("videoHover", facts) else { return }
        if visibility["hideCursor"]?.isTruthy == true { hideCursorIfAllowed() }
        hideControls.set(visibility["hide"]?.isTruthy == true)
    }

    private func setHandlersOn(window: Window) {
        observeCursorFocus(on: window)
        updateIdleTimer()
        let initiallyHidden = interactionPolicy.decide("videoWindowAttached", .bool(view.mediaPlayer._mouseInside()),
                                                      .bool(forceHiddenControls)).isTruthy
        hideControls.set(initiallyHidden)

        func pointerOverWindowContent(_ controller: SVideoController) -> Bool {
            guard let window = controller.view.window, let contentView = window.contentView else { return false }
            return contentView.hitTest(contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)) != nil
        }
        let updateHover: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self else { return .rejected }
            if pointerOverWindowContent(self) { self.updateControlVisibility() }
            self.updateIdleTimer()
            return .rejected
        }
        let trackPointer: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            if (event.type == .leftMouseDown && self.view.mediaPlayer._mouseInside())
                || (event.type == .leftMouseUp && pointerOverWindowContent(self)) {
                self.updateControlVisibility(true)
            }
            self.updateIdleTimer()
            return self.view.trackControlsMouse(event) ? .invoked : .rejected
        }
        for event: NSEvent.EventType in [.mouseMoved, .mouseExited, .mouseEntered] {
            window.set(mouseHandler: updateHover, with: self, for: event, priority: .modal)
        }
        for event: NSEvent.EventType in [.leftMouseDragged, .leftMouseDown, .leftMouseUp] {
            window.set(mouseHandler: trackPointer, with: self, for: event, priority: .modal)
        }

        #if DEBUG
        let fromUser1 = TelegramUser(id: PeerId(1), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName1, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let fromUser2 = TelegramUser(id: PeerId(2), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName2, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let message = Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: "10.3.0 - [FirebaseAnalytics][I-ACS002002] Measurement timer scheduled to fire in approx. (s): -0.0616508722305297910.3.0 - [FirebaseAnalytics][I-ACS002002] Measurement timer scheduled to fire in approx. (s): -0.06165087223052979", attributes: [AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "https://t.me/durov", buttonText: "Please", sponsorInfo: "Durov Corp.", additionalInfo: "", canReport: true, hasContentMedia: false, minDisplayDuration: 10, maxDisplayDuration: 20)], media: [], peers: SimpleDictionary([fromUser2.id: fromUser2, fromUser1.id: fromUser1]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        window.setGalleryKeyHandler({ [weak self] _ in
            self?.runAdMessages([message], betweenDelay: 15)
            return .invoked
        }, with: self, for: .T, priority: .supreme, modifierFlags: [.command])
        #endif

        SVideoController.setPlaybackKeyHandlers(on: window, with: self) { [weak self] forward in
            self?.stepFrame(forward: forward)
        }
    }

    static func setPlaybackKeyHandlers(on window: Window, with owner: NSObject, stepFrame: @escaping (Bool) -> Void) {
        for (key, forward) in [(KeyboardKey.Comma, false), (.Period, true)] {
            window.setGalleryKeyHandler({ _ in
                stepFrame(forward)
                return .invoked
            }, with: owner, for: key, priority: .modal)
        }
    }

    func activate() {
        view.setCaptionSource(isControlsLimited || message?.adAttribute != nil ? nil : reference)
        mediaControlsActive = !isControlsLimited
        activateMediaControls()
        if let window { setHandlersOn(window: window) }
    }

    func deactivate() {
        view.setCaptionSource(nil)
        if !pictureInPicture { deactivateMediaControls() }
        hideOnIdleDisposable.set(nil)
        if let displayActivity { ProcessInfo.processInfo.endActivity(displayActivity) }
        displayActivity = nil
        stopObservingCursorFocus()
        showCursorIfHidden()
        window?.removeAllHandlers(for: self)
    }

    public func unhideControlsIfNeeded() {
        forceHiddenControls = false
        updateIdleTimer()
        if controlsIsHidden { hideControls.set(false) }
    }

    private func runAdMessages(_ messages: [Message], betweenDelay: Int32?) {
        guard let first = messages.first else { return }
        let context = self.context
        var advance: ((Message) -> Void)?
        let arguments = SVideoAdsArguments(removeAd: { [weak self] current, all, intime in
            guard let window = self?.window else { return }
            guard intime else { advance?(current); return }
            if context.isPremium {
                if all {
                    _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                    self?.view.set(adMessage: nil, arguments: nil)
                }
                LoomAppUI.toast(L.chat.disableAdTooltip, for: window)
            } else {
                AppActions.perform(.featureShowPremiumBoarding, context, (window, .noAds, true, nil, nil))
            }
        }, maybeNext: { advance?($0) }, markAsSeen: { [weak self] current in
            if let adAttribute = current.adAttribute { self?.adContext?.markAsSeen(opaqueId: adAttribute.opaqueId) }
        }, invoke: { [weak self] current in
            if let adAttribute = current.adAttribute {
                self?.adContext?.markAction(opaqueId: adAttribute.opaqueId, media: true, fullscreen: true)
                AppActions.perform(.galleryOpenAdUrl, context, (adAttribute.url, { peerId, toChat, messageId, initialAction in
                    getGalleryViewer()?.openInfo(peerId, toChat, messageId, initialAction)
                }))
            }
        })
        advance = { [weak self, weak arguments] current in
            guard let arguments else { return }
            let index = messages.firstIndex(of: current)
            self?.view.set(adMessage: nil, arguments: nil)
            if let index, index < messages.count - 1 {
                self?.updateControlVisibility()
                if let betweenDelay {
                    self?.nextAdDisposable.set((Signal<NoValue, NoError>.complete() |> delay(Double(betweenDelay), queue: .mainQueue())).start(completed: {
                        self?.view.set(adMessage: messages[index + 1], arguments: arguments)
                    }))
                }
            } else {
                self?.nextAdDisposable.set(nil)
            }
        }
        view.set(adMessage: first, arguments: arguments)
    }

    private func connectPlayer() {
        let account = self.account
        bind(player: mediaPlayer)

        if !(mediaPlayer is HLSVideoNativeContentView), !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) {
            partDisposable.set(preloadVideoPrefix(postbox: account.postbox, userLocation: .other, userContentType: .init(file: reference.media), resourceReference: reference.resourceReference(reference.media.resource), duration: 3.0).start())
        }

        if let message, let peer = message.peers[message.id.peerId], peer.isChannel {
            let adContext = context.engine.messages.adMessages(peerId: message.id.peerId, messageId: message.id)
            self.adContext = adContext
            var invoked = false
            adStateDisposable.set(combineLatest(queue: .mainQueue(), adContext.state, status).startStrict(next: { [weak self] values in
                let (_, messages, startDelay, betweenDelay) = values.0
                guard !messages.isEmpty, let startDelay, !invoked, Int32(values.1.timestamp) >= startDelay else { return }
                self?.runAdMessages(messages, betweenDelay: betweenDelay)
                invoked = true
            }))
        }

        view.layerContentsRedrawPolicy = .duringViewResize
        view.isControlsLimited = isControlsLimited
        view.isStreamable = reference.media.isStreamable
        hideControlsDisposable.set(hideControls.get().start(next: { [weak self] hide in
            self?.view.hideControls(hide)
            self?.controlsIsHidden = hide
        }))

        let statusValue = Atomic<MediaPlayerStatus?>(value: nil)
        let duration = Double(reference.media.duration ?? 0)
        statusDisposable.set((playerStatus.get() |> deliverOnMainQueue).start(next: { [weak self] status in
            let status = status.withUpdatedDuration(status.duration != 0 ? status.duration : duration)
            switch status.status {
            case .playing, .buffering(_, true):
                if self?.displayActivity == nil { self?.displayActivity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Video Playing") }
            case .paused, .buffering(_, false):
                if let activity = self?.displayActivity { ProcessInfo.processInfo.endActivity(activity) }
                self?.displayActivity = nil
            }
            _ = statusValue.swap(status)
            self?.view.status = status
            if self?.mediaControlsActive == true {
                self?.mediaControls?.setupNowPlaying(videoTitle: L.chat.listVideo, status: status)
            }
        }))

        bufferingDisposable.set((playerBufferingStatus.get() |> deliverOnMainQueue).start(next: { [weak self] in
            self?.view.bufferingStatus = $0
        }))

        scrubbingFrameDisposable = (scrubbingFrame.get() |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            let live = (Platform.current.input.pressedMouseButtons & (1 << 0)) != 0 && self.view.mouseDownIncontrols
            if let result {
                self.view.showScrubblerPreviewIfNeeded(live: live)
                self.view.setCurrentScrubblingState(result, live: live)
            } else {
                self.view.hideScrubblerPreviewIfNeeded(live: live)
            }
        })

        var paused: Bool? = nil
        view.interactions = SVideoInteractions(playOrPause: { [weak self] in
            self?.playOrPause()
        }, rewind: { [weak self] timestamp in
            guard let self else { return }
            self.frameStepTimestamp = timestamp
            self.frameStepDisposable?.dispose()
            self.frameStepDisposable = nil
            self.view.hideFrameStepOverlay()
            self.mediaPlayer.seek(timestamp)
        }, scrobbling: { [weak self] timecode in
            guard let self else { return }
            if let timecode, let videoFramePreview = self.videoFramePreview {
                if !self.scrubbingFrames {
                    self.scrubbingFrames = true
                    self.scrubbingFrame.set(videoFramePreview.generatedFrames |> map(Optional.init))
                }
                videoFramePreview.generateFrame(at: timecode)
            } else {
                self.scrubbingFrame.set(.single(nil))
                self.videoFramePreview?.cancelPendingFrames()
                self.scrubbingFrames = false
            }
        }, volume: { [weak self] value in
            self?.mediaPlayer.setVolume(value)
            FastSettings.setVolumeRate(value)
            self?.view.status = statusValue.modify { $0?.withUpdatedVolume(value) }
        }, toggleFullScreen: { [weak self] in self?.toggleFullScreen() },
           togglePictureInPicture: { [weak self] in self?.togglePictureInPicture() },
           closePictureInPicture: { closePipVideo() },
           setBaseRate: { [weak self] in self?.setBaseRate($0) },
           pause: { [weak self] in
               if self?.isPaused == false {
                   self?.pause()
                   paused = true
               }
           }, play: { [weak self] in
               if paused == true {
                   self?.play()
                   paused = nil
               }
           })

        if let message {
            let throttled = playerStatus.get() |> mapToThrottled { next in
                .single(next) |> then(.complete() |> delay(2.0, queue: Queue.concurrentDefaultQueue()))
            }
            mediaPlaybackStateDisposable.set(throttled.startStrict(next: { status in
                let state: MediaPlaybackStoredState?
                switch galleryPlaybackStoredPosition(timestamp: status.timestamp, duration: status.duration, isPlaying: status.status == .playing) {
                case .keep:
                    return
                case .clear:
                    state = nil
                case let .save(timestamp):
                    state = MediaPlaybackStoredState(timestamp: timestamp)
                }
                _ = updateMediaPlaybackStoredStateInteractively(engine: TelegramEngine(account: account), messageId: message.id, state: state).startStandalone()
            }))
        }
    }

    public func togglePictureInPicture() {
        guard let function = togglePictureInPictureImpl else { return }
        if fullScreenRestoreState != nil { toggleFullScreen() }
        pictureInPicture.toggle()
        window?.removeAllHandlers(for: self)
        function(pictureInPicture, self)
        if let window = view.window?.contentView?.window as? Window { setHandlersOn(window: window) }
        view.set(isInPictureInPicture: pictureInPicture)
    }

    private func stepFrame(forward: Bool) {
        guard isPaused, let status = view.status else { return }
        let frameDuration = 1.0 / 30.0
        let currentTimestamp = frameStepTimestamp ?? status.timestamp
        let timestamp = forward ? min(status.duration, currentTimestamp + frameDuration) : max(0, currentTimestamp - frameDuration)
        frameStepTimestamp = timestamp
        mediaPlayer.seek(timestamp)
        if isHLSVideo(file: reference.media), let videoFramePreview {
            frameStepDisposable?.dispose()
            frameStepDisposable = (firstFrameStepImage(from: videoFramePreview.generatedFrames) |> deliverOnMainQueue).start(next: { [weak self] in
                self?.view.showFrameStepImage($0)
            })
            videoFramePreview.generateFrame(at: timestamp)
        }
    }

    public func toggleFullScreen() {
        guard let screen = Platform.current.screens.main else { return }
        if let window = fullScreenWindow, let state = fullScreenRestoreState {
            let topInset = screen.safeAreaInsets.top
            window.setFrame(NSMakeRect(screen.frame.minX + state.rect.minX, screen.frame.minY + screen.frame.height - state.rect.maxY - topInset, state.rect.width, state.rect.height), display: true, animate: true)
            window.orderOut(nil)
            view.frame = state.rect
            state.view.addSubview(view)
            view.set(isInFullScreen: false)
            mediaPlayer.setVideoLayerGravity(.resizeAspectFill)
            window.removeAllHandlers(for: self)
            if let window = self.window {
                setHandlersOn(window: window)
                window.makeKeyAndOrderFront(nil)
            }
            fullScreenWindow = nil
            fullScreenRestoreState = nil
        } else {
            mediaPlayer.setVideoLayerGravity(.resizeAspect)
            fullScreenRestoreState = (rect: view.frame, view: view.superview!)
            let fsWindow = Window(contentRect: NSMakeRect(view.frame.minX, screen.frame.height - view.frame.maxY, view.frame.width, view.frame.height), styleMask: [.fullSizeContentView, .borderless], backing: .buffered, defer: true, screen: screen.nativeScreen)
            fullScreenWindow = fsWindow
            setHandlersOn(window: fsWindow)
            fsWindow.set(escape: { [weak self] _ in
                self?.toggleFullScreen()
                return .invoked
            }, with: self, priority: .modal)
            fsWindow.keyRoutingParent = window
            window?.removeAllHandlers(for: self)
            fsWindow.colorSpace = nil
            fsWindow.isReleasedWhenClosed = false
            fsWindow.isOpaque = true
            fsWindow.hasShadow = false
            fsWindow.level = .screenSaver
            view.frame = view.bounds
            fsWindow.contentView?.addSubview(view)
            view.set(isInFullScreen: true)
            fsWindow.makeKeyAndOrderFront(nil)
            fsWindow.setFrame(screen.frame, display: true, animate: true)
        }
    }

    deinit {
        [statusDisposable, bufferingDisposable, hideOnIdleDisposable, hideControlsDisposable, mediaPlaybackStateDisposable, adStateDisposable, nextAdDisposable, partDisposable].forEach { $0.dispose() }
        frameStepDisposable?.dispose()
        scrubbingFrameDisposable?.dispose()
        if let displayActivity { ProcessInfo.processInfo.endActivity(displayActivity) }
        stopObservingCursorFocus()
        showCursorIfHidden()
    }
}

func firstFrameStepImage(from frames: Signal<MediaPlayerFramePreviewResult, NoError>) -> Signal<CGImage, NoError> {
    frames |> mapToSignal { result -> Signal<CGImage, NoError> in
        if case let .image(image) = result { return .single(image) }
        return .complete()
    } |> take(1)
}
