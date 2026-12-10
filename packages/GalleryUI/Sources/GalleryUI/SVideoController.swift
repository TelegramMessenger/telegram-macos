import Cocoa
import TGUIKit
import TelegramCore
import TelegramMediaPlayer
import SwiftSignalKit
import Postbox
import RangeSet
import IOKit.pwr_mgt
import MediaPlayerCore
import VideoPreload
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MessageUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils
import TelegramMediaResources
import FeatureNavigation
import InputDataUI


private func makePlayer(engine: TelegramEngine, reference: FileMediaReference, fetchAutomatically: Bool = false, isProtected: Bool = false) -> (UniversalVideoContentView & NSView) {
    let account = engine.account
    let player: (UniversalVideoContentView & NSView)
    if isHLSVideo(file: reference.media), let hlsPlayer = HLSVideoNativeContentView(engine: engine, userLocation: reference.userLocation, fileReference: reference, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, initialQuality: FastSettings.videoQuality) {
        player = hlsPlayer
    } else if shouldUseChunkedVideoPlayer(file: reference.media) {
        player = ChunkedNativeMediaPlayer(postbox: account.postbox, reference: reference, fetchAutomatically: fetchAutomatically, preventsCapture: isProtected)
    } else {
        player = NativeMediaPlayer(postbox: account.postbox, reference: reference, fetchAutomatically: fetchAutomatically)
    }
    return player
}

private final class ReleasedVideoContentView: View, UniversalVideoContentView {
    let duration: Double
    private let placeholderStatus: MediaPlayerStatus

    init(timestamp: Double, duration: Double) {
        self.duration = duration
        self.placeholderStatus = MediaPlayerStatus(generationTimestamp: 0, duration: duration, dimensions: CGSize(), timestamp: timestamp, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, seekId: 0, status: .paused)
        super.init(frame: NSZeroRect)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var ready: Signal<Void, NoError> {
        return .single(Void())
    }

    var status: Signal<MediaPlayerStatus, NoError> {
        return .single(placeholderStatus)
    }

    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        return .single(nil)
    }

    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
    }

    func play() {
    }

    func pause() {
    }

    func togglePlayPause() {
    }

    func setSoundEnabled(_ value: Bool) {
    }

    func setVolume(_ value: Float) {
    }

    func seek(_ timestamp: Double) {
    }

    func seek(_ timestamp: Double, play: Bool) {
    }

    func playOnceWithSound(playAndRecord: Bool, actionAtEnd: MediaPlayerActionAtEnd) {
    }

    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
    }

    func setSoundMuted(soundMuted: Bool) {
    }

    func setBaseRate(_ baseRate: Double) {
    }

    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {
    }

    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        return nil
    }

    func addPlaybackCompleted(_ f: @escaping () -> Void) -> Int {
        return 0
    }

    func removePlaybackCompleted(_ index: Int) {
    }

    func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
    }
}

public enum SVideoStyle {
    case regular
    case pictureInPicture
}



public class SVideoController: GenericViewController<SVideoView>, PictureInPictureControl {
    
    
   
    
    
    public var style: SVideoStyle = .regular
    private var fullScreenWindow: Window?
    private var fullScreenRestoreState: (rect: NSRect, view: NSView)?
    public private(set) var mediaPlayer: (UniversalVideoContentView & NSView)!
    private let playerStatus = Promise<MediaPlayerStatus>()
    private let playerBufferingStatus = Promise<(RangeSet<Int64>, Int64)?>()
    public private(set) var isPlayerReleased: Bool = false
    public private(set) var hasPlayed: Bool = false
    private let reference: FileMediaReference
    private let statusDisposable = MetaDisposable()
    private let bufferingDisposable = MetaDisposable()
    private let hideOnIdleDisposable = MetaDisposable()
    private var isCursorHidden: Bool = false
    private var cursorFocusObservers: [NSObjectProtocol] = []
    private let hideControlsDisposable = MetaDisposable()
    private let account: Account
    private let context: any AccountContextProtocol
    private var pictureInPicture: Bool = false
    private var hideControls: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)
    private var controlsIsHidden: Bool = false
    public var togglePictureInPictureImpl:((Bool, PictureInPictureControl)->Void)?
    
    private var isPaused: Bool = true
    private let mediaControls = GalleryHooks.shared.makeMediaPlaybackControl()
    private var mediaControlsActive = false
    private var forceHiddenControls: Bool = false
    private var _videoFramePreview: MediaPlayerFramePreview?
    private var mode: PictureInPictureControlMode = .normal
    private var frameStepTimestamp: Double?
    
    private var videoFramePreview: MediaPlayerFramePreview? {
        if let videoFramePreview = _videoFramePreview {
            return videoFramePreview
        } else {
            let qualityState = self.genericView.mediaPlayer.videoQualityState()
            if let qualityState = qualityState, !qualityState.available.isEmpty {
                if let minQuality = HLSVideoContent.minimizedHLSQuality(file: reference)?.file {
                    self._videoFramePreview = MediaPlayerFramePreview(postbox: account.postbox, fileReference: minQuality)
                } else {
                    _videoFramePreview = nil
                }
            } else {
                self._videoFramePreview = MediaPlayerFramePreview(postbox: account.postbox, fileReference: reference)
            }
        }
        return _videoFramePreview
    }
    
    
    public func setMode(_ mode: PictureInPictureControlMode, animated: Bool) {
        genericView.setMode(mode, animated: animated)
        self.mode = mode
    }
    
    private var scrubbingFrame = Promise<MediaPlayerFramePreviewResult?>(nil)
    private var scrubbingFrames = false
    private var scrubbingFrameDisposable: Disposable?
    private var frameStepDisposable: Disposable?
    private let isProtected: Bool
    private let isControlsLimited: Bool
    private let message: Message?
    
    private let partDisposable = MetaDisposable()
    
    private let mediaPlaybackStateDisposable = MetaDisposable()
    
    private var endPlaybackId: Int?
    
    private var adContext: AdMessagesHistoryContext?
    private let adStateDisposable = MetaDisposable()
    private let nextAdDisposable = MetaDisposable()

    public init(context: any AccountContextProtocol, reference: FileMediaReference, message: Message?, fetchAutomatically: Bool = false, isProtected: Bool = false, isControlsLimited: Bool = false) {
        self.reference = reference
        self.account = context.account
        self.isProtected = isProtected
        self.isControlsLimited = isControlsLimited
        self.message = message
        self.context = context
        super.init()
        bar = .init(height: 0)
        mediaControls?.play = { [weak self] in
            guard let self, self.mediaControlsActive else { return false }
            self.play()
            return true
        }
        mediaControls?.pause = { [weak self] in
            guard let self, self.mediaControlsActive else { return false }
            self.pause()
            return true
        }
        mediaControls?.togglePlayPause = { [weak self] in
            guard let self, self.mediaControlsActive else { return false }
            self.playOrPause()
            return true
        }
    }

    private func activateMediaControls() {
        guard mediaControlsActive else { return }
        mediaControls?.activate()
        mediaControls?.updateControlsAvaiability(nextEnabled: false, prevEnabled: false, seekEnabled: false)
        if let status = genericView.status {
            mediaControls?.setupNowPlaying(videoTitle: L.chat.listVideo, status: status)
        }
    }

    func deactivateMediaControls() {
        mediaControlsActive = false
        mediaControls?.clearNowPlaying()
    }

    public var status: Signal<MediaPlayerStatus, NoError> {
        return playerStatus.get()
    }

    public var playbackPosition: (timestamp: Double, duration: Double)? {
        guard isLoaded(), let status = genericView.status else {
            return nil
        }
        return (status.timestamp, status.duration)
    }

    private func bind(player: (UniversalVideoContentView & NSView)) {
        playerStatus.set(player.status |> deliverOnMainQueue)
        playerBufferingStatus.set(player.bufferingStatus |> deliverOnMainQueue)
        guard !(player is ReleasedVideoContentView) else {
            return
        }
        if let duration = reference.media.duration, duration < 30 {
            player.setActionAtEnd(.loop({ [weak self] in
                Queue.mainQueue().async {
                    self?.updateIdleTimer()
                }
            }))
        } else {
            endPlaybackId = player.addPlaybackCompleted { [weak self] in
                DispatchQueue.main.async {
                    if let duration = self?.mediaPlayer.duration, duration < 30 {
                        self?.mediaPlayer.seek(0, play: true)
                    } else {
                        self?.isPaused = true
                    }
                    self?.hideControls.set(false)
                    self?.updateIdleTimer()
                }
            }
        }
    }

    private func swapPlayer(_ player: (UniversalVideoContentView & NSView)) {
        let previous = self.mediaPlayer
        if let previous, let endPlaybackId {
            previous.removePlaybackCompleted(endPlaybackId)
        }
        self.endPlaybackId = nil
        previous?.pause()
        if isLoaded() {
            scrubbingFrame.set(.single(nil))
            _videoFramePreview?.cancelPendingFrames()
            scrubbingFrames = false
            frameStepDisposable?.dispose()
            frameStepDisposable = nil
            frameStepTimestamp = nil
        }
        _videoFramePreview = nil
        self.mediaPlayer = player
        bind(player: player)
        if isLoaded() {
            genericView.replace(mediaPlayer: player)
        }
    }

    @discardableResult
    public func releasePlayer(resumeAt timestamp: Double) -> Bool {
        guard isLoaded(), !isPlayerReleased, !pictureInPicture, fullScreenRestoreState == nil else {
            return false
        }
        let duration = genericView.status?.duration ?? mediaPlayer.duration
        isPaused = true
        isPlayerReleased = true
        swapPlayer(ReleasedVideoContentView(timestamp: timestamp, duration: duration))
        return true
    }

    public func restorePlayer(resumeAt timestamp: Double) {
        guard isPlayerReleased else {
            return
        }
        isPlayerReleased = false
        let player = makePlayer(engine: context.engine, reference: reference, isProtected: isProtected)
        swapPlayer(player)
        if timestamp > 0 {
            player.seek(timestamp, play: false)
        }
    }
    
    public func play(_ startTime: TimeInterval? = nil) {
        let view = self.genericView
        activateMediaControls()
        if let startTime = startTime, startTime > 0 {
            view.mediaPlayer.seek(startTime, play: true)
        } else {
            view.mediaPlayer.play()
        }
        self.isPaused = false
        self.frameStepTimestamp = nil
        view.hideFrameStepOverlay()
    }
    
    public func setBaseRate(_ baseRate: Double) {        
        mediaPlayer.setBaseRate(baseRate)
        FastSettings.setPlayingVideoRate(baseRate)
        if isLoaded() {
            genericView.refreshOptions()
        }
    }
    
    public func playOrPause() {
        activateMediaControls()
        self.isPaused = !self.isPaused
        self.frameStepTimestamp = nil
        if !self.isPaused {
            self.genericView.hideFrameStepOverlay()
        }
        mediaPlayer.togglePlayPause()
    }

    public func pause() {
        self.isPaused = true
        self.frameStepTimestamp = nil
        mediaPlayer.pause()
    }

    public func play() {
        self.isPaused = false
        self.frameStepTimestamp = nil
        self.play(nil)
    }
    
    public func didExit() {
        if pictureInPicture {
            deactivateMediaControls()
        }
    }
    
    public func isPlaying() -> Bool {
        return !self.isPaused
    }
    
    
    private func updateIdleTimer() {
        showCursorIfHidden()
        hideOnIdleDisposable.set((Signal<NoValue, NoError>.complete() |> delay(1.0, queue: Queue.mainQueue())).start(completed: { [weak self] in
            guard let `self` = self else {return}
            let hide = !self.genericView.isInMenu && !self.genericView.insideControls && !contextMenuOnScreen()
            self.hideControls.set(hide)
            if hide {
                self.hideCursorIfAllowed()
            }
        }))
    }

    private func hideCursorIfAllowed() {
        guard !isCursorHidden, !pictureInPicture, NSApp.isActive else {
            return
        }
        guard let window = genericView.window, window.isKeyWindow, let contentView = window.contentView else {
            return
        }
        let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard contentView.bounds.contains(point) else {
            return
        }
        NSCursor.hide()
        isCursorHidden = true
    }

    private func showCursorIfHidden() {
        if isCursorHidden {
            NSCursor.unhide()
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
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: restore),
        ]
    }

    private func stopObservingCursorFocus() {
        for observer in cursorFocusObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        cursorFocusObservers = []
    }
    
    private func updateControlVisibility(_ isMouseUpOrDown: Bool = false) {
        
        
        if let rootView = genericView.superview?.superview {
            var hide = !genericView._mouseInside() && !genericView.insideControls && !rootView.isHidden && (NSEvent.pressedMouseButtons & (1 << 0)) == 0
            
           
            if !hide, (NSEvent.pressedMouseButtons & (1 << 0)) != 0 {
                hide = genericView.controlsStyle.isPip
            }

            
            if self.fullScreenWindow != nil && isMouseUpOrDown, !genericView.insideControls {
                hide = true
                if !self.isPaused, !contextMenuOnScreen() {
                    self.hideCursorIfAllowed()
                }
            }
            if contextMenuOnScreen() {
                hide = false
            }
            hideControls.set(hide || forceHiddenControls)
        } else {
            hideControls.set(forceHiddenControls)
        }
    }
    
    
    
    private func setHandlersOn(window: Window) {
        
        observeCursorFocus(on: window)
        updateIdleTimer()
        
        _ = self.account
        
        let mouseInsidePlayer = genericView.mediaPlayer._mouseInside()
        
        hideControls.set(!mouseInsidePlayer || forceHiddenControls)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            if let window = self?.genericView.window, let contentView = window.contentView {
                let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if contentView.hitTest(point) != nil {
                    self?.updateControlVisibility()
                }
            }
            self?.updateIdleTimer()
            return .rejected
        }, with: self, for: .mouseMoved, priority: .modal)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            if let window = self?.genericView.window, let contentView = window.contentView {
                let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if contentView.hitTest(point) != nil {
                    self?.updateControlVisibility()
                }
            }
            self?.updateIdleTimer()
            return .rejected
        }, with: self, for: .mouseExited, priority: .modal)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            guard let self else { return .rejected }
            self.updateIdleTimer()
            return self.genericView.trackControlsMouse(event) ? .invoked : .rejected
        }, with: self, for: .leftMouseDragged, priority: .modal)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            if let window = self?.genericView.window, let contentView = window.contentView {
                let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if contentView.hitTest(point) != nil {
                    self?.updateControlVisibility()
                }
            }
            self?.updateIdleTimer()
            return .rejected
        }, with: self, for: .mouseEntered, priority: .modal)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            guard let self else { return .rejected }
            if self.genericView.mediaPlayer._mouseInside() {
                self.updateControlVisibility(true)
            }
            self.updateIdleTimer()
            return self.genericView.trackControlsMouse(event) ? .invoked : .rejected
        }, with: self, for: .leftMouseDown, priority: .modal)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            if let window = self.genericView.window, let contentView = window.contentView {
                let point = contentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if contentView.hitTest(point) != nil {
                    self.updateControlVisibility(true)
                }
            }
            self.updateIdleTimer()
            return self.genericView.trackControlsMouse(event) ? .invoked : .rejected
        }, with: self, for: .leftMouseUp, priority: .modal)
        
        #if DEBUG
        let fromUser1 = TelegramUser(id: PeerId(1), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName1, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        
        let fromUser2 = TelegramUser(id: PeerId(2), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName2, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

        let timestamp2: Int32 = 60 * 22 + 60 * 60 * 18

        
        let message = Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: timestamp2, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: "10.3.0 - [FirebaseAnalytics][I-ACS002002] Measurement timer scheduled to fire in approx. (s): -0.0616508722305297910.3.0 - [FirebaseAnalytics][I-ACS002002] Measurement timer scheduled to fire in approx. (s): -0.06165087223052979", attributes: [AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "https://t.me/durov", buttonText: "Please", sponsorInfo: "Durov Corp.", additionalInfo: "", canReport: true, hasContentMedia: false, minDisplayDuration: 10, maxDisplayDuration: 20)], media: [], peers:SimpleDictionary([fromUser2.id : fromUser2, fromUser1.id : fromUser1]) , associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

      
        
        window.setGalleryKeyHandler({ [weak self] _ in
            self?.runAdMessages([message], 10, 15)

            return .invoked
        }, with: self, for: .T, priority: .supreme, modifierFlags: [.command])
        #endif

        window.setGalleryKeyHandler({ [weak self] _ in
            self?.stepFrameBackward()
            return .invoked
        }, with: self, for: .Comma, priority: .modal)

        window.setGalleryKeyHandler({ [weak self] _ in
            self?.stepFrameForward()
            return .invoked
        }, with: self, for: .Period, priority: .modal)

    }
    
    private let screenSleep = ScreenSleepAssertion(reason: "Video Playing")
    
    
    
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        mediaControlsActive = !isControlsLimited
        activateMediaControls()

        if let window = window {
            setHandlersOn(window: window)
        }
        
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        if !pictureInPicture {
            deactivateMediaControls()
        }
        super.viewWillDisappear(animated)
        super.viewDidDisappear(animated)
        hideOnIdleDisposable.set(nil)
        _ = screenSleep.enableScreenSleep()
        stopObservingCursorFocus()
        showCursorIfHidden()
        window?.removeAllHandlers(for: self)
        
    }
    
    public var isPictureInPicture: Bool {
        return self.pictureInPicture
    }
    
    
    public func hideControlsIfNeeded(_ forceHideControls: Bool = false) -> Bool {
        self.forceHiddenControls = forceHideControls
        if !controlsIsHidden {
            hideControls.set(true)
            return true
        }
        
        return false
    }
    
    public func unhideControlsIfNeeded(_ forceUnhideControls: Bool = true) -> Bool {
        forceHiddenControls = !forceUnhideControls
        if controlsIsHidden {
            hideControls.set(forceUnhideControls)
            return true
        }
        return false
    }
    
    private func runAdMessages(_ messages: [Message], _ startDelay: Int32, _ betweenDelay: Int32?) {
        
        let context = self.context
        
        var makeNext:((Message, Bool)->Void)? = nil
        
        let arguments = SVideoAdsArguments(context: context, removeAd: { [weak self] current, all, intime in
            guard let window = self?.window else {
                return
            }
            if !intime {
                makeNext?(current, true)
            } else {
                if context.isPremium {
                    if all {
                        _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                        self?.genericView.set(adMessage: nil, arguments: nil, animated: true)
                    }
                    showModalText(for: window, text: L.chat.disableAdTooltip)
                } else {
                    AppActions.perform(.featureShowPremiumBoarding, context, (window, .noAds, true, nil, nil))
                }
            }
        }, maybeNext: { current in
            makeNext?(current, true)
        }, markAsSeen: { [weak self] current in
            if let adAttribute = current.adAttribute {
                self?.adContext?.markAsSeen(opaqueId: adAttribute.opaqueId)
            }
        }, invoke: { [weak self] current in
            if let adAttribute = current.adAttribute {
                self?.adContext?.markAction(opaqueId: adAttribute.opaqueId, media: true, fullscreen: true)
                AppActions.perform(.galleryOpenAdUrl, context, (adAttribute.url, { peerId, toChat, messageId, initialAction in
                    getGalleryViewer()?.openInfo(peerId, toChat, messageId, initialAction)
                }))
            }
        })
        
        makeNext = { [weak self, weak arguments] current, remove in
            guard let arguments else {
                return
            }
            let index = messages.firstIndex(where: { $0 == current })
            if let index, index < messages.count - 1 {
                if remove {
                    self?.genericView.set(adMessage: nil, arguments: nil, animated: true)
                    self?.updateControlVisibility()
                }
                if let betweenDelay {
                    self?.nextAdDisposable.set(delaySignal(Double(betweenDelay)).start(completed: {
                        self?.genericView.set(adMessage: messages[index + 1], arguments: arguments, animated: true)
                    }))
                }
            } else {
                self?.genericView.set(adMessage: nil, arguments: nil, animated: true)
                self?.nextAdDisposable.set(nil)
            }
        }
        
        
        if let first = messages.first {
            self.genericView.set(adMessage: first, arguments: arguments, animated: true)
        }
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        let account = self.account
        bind(player: mediaPlayer)
        
        if !(self.mediaPlayer is HLSVideoNativeContentView), !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) {
            let preload = preloadVideoPrefix(postbox: account.postbox, userLocation: .other, userContentType: .init(file: reference.media), resourceReference: reference.resourceReference(reference.media.resource), duration: 3.0)
            partDisposable.set(preload.start())
        }
        
        if let message, let peer = message.peers[message.id.peerId], peer.isChannel {
            let adContext = context.engine.messages.adMessages(peerId: message.id.peerId, messageId: message.id)
            self.adContext = adContext
            
            var invoked: Bool = false
            
            adStateDisposable.set(combineLatest(queue:.mainQueue(), adContext.state, status).startStrict(next: { [weak self] values in
               
                let ( _, messages, startDelay, betweenDelay) = values.0
                let status = values.1
                
                if !messages.isEmpty, let startDelay, !invoked {
                    if Int32(status.timestamp) >= startDelay {
                        self?.runAdMessages(messages, startDelay, betweenDelay)
                        invoked = true
                    }
                }
            }))
        }


        
        genericView.layerContentsRedrawPolicy = .duringViewResize

        
        genericView.isControlsLimited = isControlsLimited
        
        
        genericView.isStreamable = reference.media.isStreamable
        hideControlsDisposable.set(hideControls.get().start(next: { [weak self] hide in
            self?.genericView.hideControls(hide, animated: true)
            self?.controlsIsHidden = hide
        }))
        
        
       
        
        let statusValue:Atomic<MediaPlayerStatus?> = Atomic(value: nil)
        let updateTemporaryStatus:(_ f: (MediaPlayerStatus?)->MediaPlayerStatus?) -> Void = { [weak self] f in
            self?.genericView.status = statusValue.modify(f)
        }
        
        let duration = Double(reference.media.duration ?? 0)
        
        statusDisposable.set((playerStatus.get() |> deliverOnMainQueue).start(next: { [weak self] status in
            let status = status.withUpdatedDuration(status.duration != 0 ? status.duration : duration)
            switch status.status {
            case .playing:
                self?.hasPlayed = true
                _ = self?.screenSleep.disableScreenSleep()
            case let .buffering(_, whilePlaying):
                if whilePlaying {
                    _ = self?.screenSleep.disableScreenSleep()
                } else {
                    _ = self?.screenSleep.enableScreenSleep()
                }
            case .paused:
                _ = self?.screenSleep.enableScreenSleep()
            }
            _ = statusValue.swap(status)
           
            self?.genericView.status = status
            if self?.mediaControlsActive == true {
                self?.mediaControls?.setupNowPlaying(videoTitle: L.chat.listVideo, status: status)
            }
        }))
        _ = reference.media.resource.size ?? 0
        
        let bufferingStatus = playerBufferingStatus.get() |> deliverOnMainQueue
        
        bufferingDisposable.set(bufferingStatus.start(next: { [weak self] bufferingStatus in
            self?.genericView.bufferingStatus = bufferingStatus
        }))
        
        self.scrubbingFrameDisposable = (self.scrubbingFrame.get()
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let `self` = self else {
                    return
                }
            let live = (NSEvent.pressedMouseButtons & (1 << 0)) != 0 && self.genericView.mouseDownIncontrols
                if let result = result {
                    self.genericView.showScrubblerPreviewIfNeeded(live: live)
                    self.genericView.setCurrentScrubblingState(result, live: live)
                } else {
                    self.genericView.hideScrubblerPreviewIfNeeded(live: live)
                    // empty image
                }
            })

        var paused: Bool? = nil
        
        genericView.interactions = SVideoInteractions(playOrPause: { [weak self] in
            self?.playOrPause()
        }, rewind: { [weak self] timestamp in
            guard let self else { return }
            self.frameStepTimestamp = timestamp
            self.frameStepDisposable?.dispose()
            self.frameStepDisposable = nil
            self.genericView.hideFrameStepOverlay()
            self.mediaPlayer.seek(timestamp)
        }, scrobbling: { [weak self] timecode in
            guard let `self` = self else { return }

            if let timecode = timecode, let videoFramePreview = self.videoFramePreview {
                if !self.scrubbingFrames {
                    self.scrubbingFrames = true
                    self.scrubbingFrame.set(videoFramePreview.generatedFrames
                        |> map(Optional.init))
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
            updateTemporaryStatus { status in
                return status?.withUpdatedVolume(value)
            }
        }, toggleFullScreen: { [weak self] in
            self?.toggleFullScreen()
        }, togglePictureInPicture: { [weak self] in
            self?.togglePictureInPicture()
        }, closePictureInPicture: {
            closePipVideo()
        }, setBaseRate: { [weak self] rate in
            self?.setBaseRate(rate)
        }, pause: { [weak self] in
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
            let throttledSignal = self.playerStatus.get()
            |> mapToThrottled { next -> Signal<MediaPlayerStatus, NoError> in
                return .single(next) |> then(.complete() |> delay(2.0, queue: Queue.concurrentDefaultQueue()))
            }
            
            self.mediaPlaybackStateDisposable.set(throttledSignal.startStrict(next: { status in
                if status.duration >= 10, case .playing = status.status {
                    let storedState = MediaPlaybackStoredState(timestamp: status.timestamp)
                    let _ = updateMediaPlaybackStoredStateInteractively(engine: TelegramEngine(account: account), messageId: message.id, state: storedState).startStandalone()
                }
            }))
        }
        


        
        
        readyOnce()
    }
    
    public func togglePictureInPicture() {
        if let function = togglePictureInPictureImpl {
            if fullScreenRestoreState != nil {
                toggleFullScreen()
            }
            self.pictureInPicture = !pictureInPicture
            window?.removeAllHandlers(for: self)
            function(pictureInPicture, self)
            if let window = view.window?.contentView?.window as? Window {
                setHandlersOn(window: window)
            }
            
            genericView.set(isInPictureInPicture: pictureInPicture)
        }
    }
    
    public func togglePlayerOrPause() {
        playOrPause()
    }
    
    
    public func rewindBackward() {
        self.frameStepTimestamp = nil
        genericView.rewindBackward()
    }
    public func rewindForward() {
        self.frameStepTimestamp = nil
        genericView.rewindForward()
    }

    public func stepFrameBackward() {
        guard isPaused else { return }
        if let status = genericView.status {
            let frameDuration = 1.0 / 30.0
            let currentTimestamp = frameStepTimestamp ?? status.timestamp
            let newTimestamp = max(0, currentTimestamp - frameDuration)
            frameStepTimestamp = newTimestamp
            mediaPlayer.seek(newTimestamp)
            if isHLSVideo(file: reference.media) {
                generateFrameStepPreview(at: newTimestamp)
            }
        }
    }

    public func stepFrameForward() {
        guard isPaused else { return }
        if let status = genericView.status {
            let frameDuration = 1.0 / 30.0
            let currentTimestamp = frameStepTimestamp ?? status.timestamp
            let newTimestamp = min(status.duration, currentTimestamp + frameDuration)
            frameStepTimestamp = newTimestamp
            mediaPlayer.seek(newTimestamp)
            if isHLSVideo(file: reference.media) {
                generateFrameStepPreview(at: newTimestamp)
            }
        }
    }

    private func generateFrameStepPreview(at timestamp: Double) {
        guard let videoFramePreview = self.videoFramePreview else { return }

        frameStepDisposable?.dispose()
        frameStepDisposable = (videoFramePreview.generatedFrames
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self = self else { return }
                if case let .image(image) = result {
                    self.genericView.showFrameStepImage(image)
                }
            })
        videoFramePreview.generateFrame(at: timestamp)
    }
    
    public var isFullscreen: Bool {
        return self.fullScreenRestoreState != nil
    }
    
    public func toggleFullScreen() {
        if let screen = NSScreen.main {
            if let window = fullScreenWindow, let state = fullScreenRestoreState {
                
                var topInset: CGFloat = 0
                
                if #available(macOS 12.0, *) {
                    topInset = screen.safeAreaInsets.top
                }
                
                
                window.setFrame(NSMakeRect(screen.frame.minX + state.rect.minX, screen.frame.minY + screen.frame.height - state.rect.maxY - topInset, state.rect.width, state.rect.height), display: true, animate: true)
                window.orderOut(nil)
                view.frame = state.rect
                state.view.addSubview(view)
                
                genericView.set(isInFullScreen: false)
                mediaPlayer.setVideoLayerGravity(.resizeAspectFill)

                
                window.removeAllHandlers(for: self)
                if let window = self.window {
                    setHandlersOn(window: window)
                    window.makeKeyAndOrderFront(nil)
                }
                
                self.fullScreenWindow = nil
                self.fullScreenRestoreState = nil
            } else {
                
                mediaPlayer.setVideoLayerGravity(.resizeAspect)

                
                fullScreenRestoreState = (rect: view.frame, view: view.superview!)
                fullScreenWindow = Window(contentRect: NSMakeRect(view.frame.minX, screen.frame.height - view.frame.maxY, view.frame.width, view.frame.height), styleMask: [.fullSizeContentView, .borderless], backing: .buffered, defer: true, screen: screen)
                
                setHandlersOn(window: fullScreenWindow!)
                window?.removeAllHandlers(for: self)
                
                
                fullScreenWindow?.colorSpace = nil
                fullScreenWindow?.isReleasedWhenClosed = false
                fullScreenWindow?.isOpaque = true
                fullScreenWindow?.hasShadow = false
                fullScreenWindow?.level = .screenSaver
                self.view.frame = self.view.bounds
                fullScreenWindow?.contentView?.addSubview(self.view)
                genericView.set(isInFullScreen: true)
                fullScreenWindow?.makeKeyAndOrderFront(nil)
                fullScreenWindow?.setFrame(screen.frame, display: true, animate: true)
            }
        }
    }
    
    public override func initializer() -> SVideoView {
        mediaPlayer = makePlayer(engine: context.engine, reference: reference, isProtected: isProtected)
        return SVideoView(frame: _frameRect, mediaPlayer: self.mediaPlayer, context: context)
    }
    
    deinit {
        statusDisposable.dispose()
        bufferingDisposable.dispose()
        hideOnIdleDisposable.dispose()
        hideControlsDisposable.dispose()
        mediaPlaybackStateDisposable.dispose()
        adStateDisposable.dispose()
        nextAdDisposable.dispose()
        partDisposable.dispose()
        frameStepDisposable?.dispose()
        scrubbingFrameDisposable?.dispose()
        if let endPlaybackId {
            mediaPlayer.removePlaybackCompleted(endPlaybackId)
        }
        _ = screenSleep.enableScreenSleep()
        stopObservingCursorFocus()
        showCursorIfHidden()
    }
    
}
