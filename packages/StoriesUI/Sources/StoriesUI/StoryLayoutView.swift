import Foundation
import LoomUI
import FoundationUtils; import Colors
import TelegramCore
import SwiftSignalKit
import Postbox
import MediaPlayerCore
import TelegramMediaPlayer
import InAppSettings
import TelegramCallsCore
import TelegramContext
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils

private var _nextSeekdId: Int = 0
private func nextSeekdId() -> Int {
    _nextSeekdId += 1
    return _nextSeekdId
}

struct StoryLoading: Equatable {
    let on: Bool
    let animated: Bool
}

class StoryLayoutView {
    
    var isHighQuality: Bool = true
    fileprivate(set) var unsupported = false
    
    var media: EngineMedia? {
        if let story = self.story {
            return isHighQuality ? story.media : (story.alternativeMediaList.first ?? story.media)
        }
        return nil
    }
    
    fileprivate(set) var magnify: LoomMagnifyView?
    
    fileprivate let ready: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    
    var getReady: Signal<Bool, NoError> {
        return self.ready.get() |> filter { $0 } |> take(1)
    }
    
    enum State : Equatable {
        case waiting
        case playing(MediaPlayerStatus)
        case paused(MediaPlayerStatus)
        case loading(MediaPlayerStatus)
        case stream
        case finished
        
        var status: MediaPlayerStatus? {
            switch self {
            case let .playing(status), let .paused(status), let .loading(status):
                return status
            default:
                return nil
            }
        }
        
        func shouldBeUpdated(compared: State) -> Bool {
            switch (self, compared) {
            case let (.paused(next), .paused(previous)):
                return next.timestamp != previous.timestamp || next.seekId != previous.seekId || next.duration != previous.duration
            case (.stream, .stream), (.waiting, .waiting), (.loading, .loading), (.finished, .finished):
                return false
            default:
                return true
            }
        }
    }
    
    fileprivate(set) var story: EngineStoryItem?
    fileprivate var peer: Peer?
    fileprivate var context: (any AccountContextProtocol)?
    
    var mediaId: StoryId? {
        guard let peer, let story else { return nil }
        return StoryId(peerId: peer.id, id: story.id)
    }
    
    private(set) var state: State = .waiting
    private var timer: SwiftSignalKit.Timer?
    
    var onStateUpdate:((State)->Void)? = nil
    
    private let disposable = MetaDisposable()
    private let priorityDisposable = MetaDisposable()
    private let slot = LoomLayerSlot(interactive: true)
    fileprivate lazy var overlay = slot.view
    private(set) lazy var surface = magnify ?? overlay
    
    fileprivate func updateState(_ state: State) {
        if self.state != state, state.shouldBeUpdated(compared: self.state) {
            self.state = state
            
            switch state {
            case let .playing(status):
                self.timer?.invalidate()
                self.timer = SwiftSignalKit.Timer(timeout: max(0, self.duration - status.timestamp), repeat: false, completion: { [weak self] in
                    self?.updateState(.finished)
                }, queue: .mainQueue())
                self.timer?.start()
            default:
                self.timer?.invalidate()
                self.timer = nil
            }
            self.onStateUpdate?(state)
        }
    }
    
    required init(frame frameRect: NSRect) {
        overlay.frame = frameRect
        overlay.layer?.cornerRadius = 10
        overlay.layer?.masksToBounds = true
        slot.onResize = { [weak self] _ in self?.layout() }
    }
    
    
    deinit {
        self.timer?.invalidate()
        self.timer = nil
        self.disposable.dispose()
        self.priorityDisposable.dispose()
    }
    
    var statusMedia: Media? {
        return self.media?._asMedia()
    }

    var statusSignal: Signal<MediaResourceStatus, NoError> {
        if let context = self.context {
            if let media = self.statusMedia as? TelegramMediaImage {
                return chatMessagePhotoStatus(account: context.account, photo: media, dimension: NSMakeSize(10000, 10000))
            } else if let media = self.statusMedia as? TelegramMediaFile {
                return context.account.postbox.mediaBox.resourceStatus(media.resource)
            }
        }
        return .single(.Local)
    }
    
    
    func update(context: any AccountContextProtocol, peerId: PeerId, story: EngineStoryItem, peer: Peer?, arguments: StoryArguments?) {
        self.peer = peer
        self.context = context
        self.story = story
    }
    
    func initializeStatus() {
        var isFirst: Bool = true
        disposable.set((statusSignal |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.updateStatus(status, animated: !isFirst)
            isFirst = false
        }))
    }
    
    private var isLoadingStatus: Bool?
    private(set) var loading = StoryLoading(on: false, animated: false)
    var onLoading: ((StoryLoading) -> Void)?

    func updateStatus(_ status: MediaResourceStatus, animated: Bool) {
        let hasLoading = status != .Local
        guard isLoadingStatus != hasLoading else { return }
        isLoadingStatus = hasLoading
        loading = StoryLoading(on: hasLoading, animated: animated)
        onLoading?(loading)
    }
    
    func layout() {
        self.updateLayout(size: self.overlay.frame.size, transition: .immediate)
    }
    
    var duration: Double {
        return 7
    }
    
    func seek(toProgress progress: Double) {
        
    }
    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let magnify { magnify.contentSize = magnify.bounds.size }
    }
    
    fileprivate func playbackStatus(_ status: MediaPlayerCore.MediaPlayerPlaybackStatus, generation: Double,
                                    timestamp: @autoclosure () -> Double, volume: Float? = nil, seekId: @autoclosure () -> Int = 0) -> MediaPlayerCore.MediaPlayerStatus {
        .init(generationTimestamp: generation, duration: duration, dimensions: .zero, timestamp: timestamp(), baseRate: 1,
              volume: volume ?? FastSettings.volumeStoryRate, seekId: seekId(), status: status)
    }

    func restart() {
        updateState(.playing(playbackStatus(.playing, generation: ProcessInfo.processInfo.systemUptime, timestamp: 0)))
    }

    func appear(isMuted: Bool, volume: Float) {
        self.updateState(.waiting)
        
        if self.story != nil, let context = self.context, let media = self.media {
            switch media {
            case let .image(image):
                if let representation = largestImageRepresentation(image.representations) {
                    self.priorityDisposable.set(context.engine.resources.pushPriorityDownload(resourceId: representation.resource.id.stringRepresentation))
                }
            case let .file(file):
                self.priorityDisposable.set(context.engine.resources.pushPriorityDownload(resourceId: file.resource.id.stringRepresentation))
            default:
                self.priorityDisposable.set(nil)
            }
        }
    }
    func disappear() {
        self.updateState(.waiting)
        self.priorityDisposable.set(nil)
    }
    func pause() {
        pauseClock(volume: nil)
    }

    func bufferingPause() {
        pauseClock(volume: 1)
    }

    func play() {
        resumeClock(volume: 1)
    }

    func bufferingPlay() {
        resumeClock(volume: nil)
    }

    private func pauseClock(volume: Float?) {
        let current = state.status
        if case .paused = current?.status { return }
        if let current {
            updateState(.paused(playbackStatus(.paused, generation: current.generationTimestamp,
                timestamp: current.timestamp + (ProcessInfo.processInfo.systemUptime - current.generationTimestamp), volume: volume)))
        } else {
            updateState(.paused(playbackStatus(.paused, generation: ProcessInfo.processInfo.systemUptime, timestamp: 0)))
        }
    }

    private func resumeClock(volume: Float?) {
        let current = state.status
        if case .playing = current?.status { return }
        updateState(.playing(playbackStatus(.playing, generation: ProcessInfo.processInfo.systemUptime, timestamp: current?.timestamp ?? 0,
            volume: current == nil ? nil : volume)))
    }

    func mute() {
        
    }
    func unmute() {
        
    }
    func setVolume(_ volume: Float) {
        
    }
    
    static var size: NSSize = NSMakeSize(9 * 40, 16 * 40)
    
    static func makeView(for story: EngineStoryItem, isHighQuality: Bool, peerId: PeerId, peer: Peer?, context: any AccountContextProtocol, frame: NSRect, arguments: StoryArguments?) -> StoryLayoutView {
        let view: StoryLayoutView
        let media = story.media._asMedia()
        if let file = media as? TelegramMediaFile, file.isVideo {
            view = StoryVideoView(frame: frame)
        } else if media is TelegramMediaLiveStream {
            view = StoryLiveStreamView(frame: frame)
        } else {
            view = StoryImageView(frame: frame)
            view.unsupported = !(media is TelegramMediaImage)
        }
        view.isHighQuality = isHighQuality
        view.update(context: context, peerId: peerId, story: story, peer: peer, arguments: arguments)
        view.initializeStatus()
        return view
    }
}

class StoryLiveStreamView: StoryLayoutView {
        
    private var video: PresentationCallVideoView?
    private weak var videoCall: (any PresentationGroupCall)?
    private var videoEndpoint: String?
    private var videoRequestId = 0
    private let backgroundLayer = LoomImageLoad()
    private let avatarFetchDisposable = MetaDisposable()
    
    private var resizeBackground: ((CGSize) -> Void)?
    
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundLayer.didDisplay = { [weak host = overlay] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        overlay.layer?.insertSublayer(backgroundLayer.layer, at: 0)
    }

    
    private let initializing = MetaDisposable()
    
    deinit {
        initializing.dispose()
        avatarFetchDisposable.dispose()
    }
    
    override func initializeStatus() {
        
    }
    
    
    override func update(context: any AccountContextProtocol, peerId: PeerId, story: EngineStoryItem, peer: Peer?, arguments: StoryArguments?) {
        super.update(context: context, peerId: peerId, story: story, peer: peer, arguments: arguments)
        
        if let peer, let dimension = peer.profileImageRepresentations.last?.dimensions.size {
        
            let id = peer.profileImageRepresentations.first?.resource.id.hashValue ?? Int(peerId.toInt64())
            let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(id)), representations: peer.profileImageRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            
            let scale = overlay.backingScaleFactor > 0 ? overlay.backingScaleFactor : System.backingScale
            resizeBackground = { [weak backgroundLayer, account = context.account] size in
                let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimension, boundingSize: size, resizeMode: .blurBackground)
                backgroundLayer?.display(chatMessagePhoto(account: account, imageReference: ImageMediaReference.standalone(media: media), peer: peer, scale: scale), arguments: arguments, cached: cachedStoryMedia(media: media, arguments: arguments, scale: scale), clear: false, animate: true, cacheImage: { result in
                    cacheStoryMedia(result, media: media, arguments: arguments, scale: scale)
                })
            }
            resizeBackground?(overlay.frame.size)
            if let reference = PeerReference(peer) {
                avatarFetchDisposable.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .image, reference: .avatar(peer: reference, resource: media.representations.last!.resource)).start())
            }
        } else if let peer {
            resizeBackground = nil
            avatarFetchDisposable.set(nil)
            self.backgroundLayer.display(generateEmptyRoundAvatar(overlay.frame.size, peer: peer))
        }
        
        updateStatus(.Remote(progress: 0), animated: false)
        ready.set(true)
                
        guard let call = arguments?.interaction.presentation.mediaCall?.call, case let .liveStream(stream) = story.media else {
            self.disappear()
            return
        }
        guard self.videoCall !== call else {
            return
        }
        self.disappear()
        self.videoCall = call
        let ready = call.stateVersion |> filter { $0 > 0 } |> take(1)
        switch stream.kind {
        case .rtmp:
            self.initializing.set((ready |> deliverOnMainQueue).start(next: { [weak self, weak call] _ in
                guard let call else { return }
                self?.requestVideo(endpointId: DominantVideo.streamEndpoint, call: call)
            }))
        case .rtc:
            self.initializing.set((combineLatest(ready, call.members) |> deliverOnMainQueue).start(next: { [weak self, weak call] _, members in
                guard let self, let call, self.videoCall === call else { return }
                let channel = members?.participants.lazy.compactMap {
                    $0.requestedVideoChannel(minQuality: .full, maxQuality: .full)
                    ?? $0.requestedPresentationVideoChannel(minQuality: .full, maxQuality: .full)
                }.first
                call.setRequestedVideoList(items: channel.map { [$0] } ?? [])
                self.requestVideo(endpointId: channel?.endpointId, call: call)
            }))
        }
    }

    private func requestVideo(endpointId: String?, call: any PresentationGroupCall) {
        guard self.videoCall === call, self.videoEndpoint != endpointId else {
            return
        }
        self.videoEndpoint = endpointId
        self.videoRequestId += 1
        let requestId = self.videoRequestId
        self.removeVideo()
        if let endpointId {
            call.makeVideoView(endpointId: endpointId, videoMode: .video, completion: { [weak self, weak call] video in
                guard let self, let call, self.videoCall === call, self.videoRequestId == requestId else {
                    return
                }
                guard let video else {
                    self.videoEndpoint = nil
                    return
                }
                video.view.frame = self.overlay.bounds
                if let view = video.view.appKitView { self.overlay.addSubview(view) }
                video.setVideoContentMode(.resizeAspectFill)
                self.video = video
                self.updateStatus(.Local, animated: true)
            })
        }
    }

    private func removeVideo() {
        if let view = self.video?.view.appKitView, view.superview === self.overlay {
            view.removeFromSuperview()
        }
        self.video = nil
    }

    override func disappear() {
        self.initializing.set(nil)
        self.videoCall = nil
        self.videoEndpoint = nil
        self.videoRequestId += 1
        self.removeVideo()
    }

    override func play() {
        self.updateState(.stream)
    }
    override func pause() {
        
    }
    override func restart() {
        
    }
    
    override func layout() {
        super.layout()
        let resized = backgroundLayer.layer.frame.size != overlay.bounds.size
        backgroundLayer.layer.frame = overlay.bounds
        self.video?.view.frame = self.overlay.bounds
        
        if resized { resizeBackground?(overlay.bounds.size) }
    }
}


class StoryImageView : StoryLayoutView {
    private let imageLayer = LoomImageLoad()
    private let awaitingDisposable = MetaDisposable()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageLayer.didDisplay = { [weak self, weak overlay] image in
            if let overlay { LoomScopedImageCache.noteDisplayed(image, in: overlay) }
            self?.handleImageCacheResult(hasImage: true)
        }
        imageLayer.layer.frame = overlay.bounds
        if self is StoryVideoView {
            overlay.layer?.insertSublayer(imageLayer.layer, at: 0)
        } else {
            let zoom = LoomMagnifyView(overlay, contentSize: frameRect.size)
            zoom.maxMagnify = 2
            zoom.frame = overlay.bounds
            zoom.layer?.cornerRadius = 10
            imageLayer.layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            overlay.layer?.addSublayer(imageLayer.layer)
            magnify = zoom
        }
    }

    
    deinit {
        awaitingDisposable.dispose()
    }
    
    override func update(context: any AccountContextProtocol, peerId: PeerId, story: EngineStoryItem, peer: Peer?, arguments: StoryArguments?) {
        super.update(context: context, peerId: peerId, story: story, peer: peer, arguments: arguments)

        if unsupported {
            magnify = nil
            ready.set(true)
            return
        }

        guard let peer = peer, let peerReference = PeerReference(peer), let media = self.media?._asMedia() else {
            return
        }
        
        imageLayer.preventsCapture = story.isForwardingDisabled && peerId != context.peerId
        
        let size = overlay.frame.size
        let scale = overlay.backingScaleFactor > 0 ? overlay.backingScaleFactor : System.backingScale
        let dimensions: NSSize
        let updateImageSignal: Signal<ImageDataTransformation, NoError>
        let resource: TelegramMediaResource?
        if let image = media as? TelegramMediaImage {
            dimensions = image.representations.first?.dimensions.size ?? size
            let reference = ImageMediaReference.story(peer: peerReference, id: story.id, media: image)
            updateImageSignal = chatMessagePhoto(account: context.account, imageReference: reference, toRepresentationSize: NSMakeSize(10000, 10000), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
            resource = image.representations.last?.resource
        } else if let file = media as? TelegramMediaFile {
            dimensions = file.dimensions?.size ?? size
            let fileReference = FileMediaReference.story(peer: peerReference, id: story.id, media: file)
            updateImageSignal = chatMessageVideo(account: context.account, fileReference: fileReference, scale: scale)
            resource = nil
        } else {
            ready.set(true)
            return
        }

        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimensions.aspectFilled(size), boundingSize: size, resizeMode: .none)
        imageLayer.display(updateImageSignal, arguments: arguments, cached: cachedStoryMedia(media: media, arguments: arguments, scale: scale), clear: false, animate: true, cacheImage: { [weak media] result in
            if let media = media {
                cacheStoryMedia(result, media: media, arguments: arguments, scale: scale)
            }
        })
        
        if let resource = resource {
            let signal = context.account.postbox.mediaBox.resourceStatus(resource, approximateSynchronousValue: true) |> deliverOnMainQueue
            awaitingDisposable.set(signal.start(next: { [weak self] status in
                self?.applyMediaStatus(status)
            }))
        } else {
            awaitingDisposable.set(nil)
            waitingForMedia = false
        }
        delay(0.2, closure: { [weak self] in
            self?.ready.set(true)
        })
    }

    func handleImageCacheResult(hasImage: Bool) {
        if hasImage {
            self.ready.set(true)
        }
    }

    func applyMediaStatus(_ status: MediaResourceStatus) {
        waitingForMedia = status != .Local
        if !waitingForMedia && awaitPlaying { play() }
    }

    private var waitingForMedia = false
    private var awaitPlaying = false

    override func play() {
        awaitPlaying = waitingForMedia
        if !waitingForMedia { super.play() }
    }

    override func pause() {
        super.pause()
        awaitPlaying = false
    }

    override func disappear() {
        super.disappear()
        awaitPlaying = false
    }
    
    
    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        if magnify == nil { transition.updateFrame(layer: imageLayer.layer, frame: size.bounds) }
    }
}


class StoryVideoView : StoryImageView {
    private var mediaPlayer: MediaPlayer? = nil
    let view: MediaPlayerView
    
    private let statusDisposable = MetaDisposable()
        
    override func update(context: any AccountContextProtocol, peerId: PeerId, story: EngineStoryItem, peer: Peer?, arguments: StoryArguments?) {
        super.update(context: context, peerId: peerId, story: story, peer: peer, arguments: arguments)
        
        guard let peer = peer, let peerReference = PeerReference(peer), let media = self.media?._asMedia() else {
            return
        }
        
        let file = media as! TelegramMediaFile
        let reference = FileMediaReference.story(peer: peerReference, id: story.id, media: file)
        self.mediaPlayer?.pause()
        let mediaPlayer = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(peerId), userContentType: .video, reference: reference.resourceReference(file.resource), streamable: true, video: true, preferSoftwareDecoding: false, isSeekable: false, enableSound: true, volume: FastSettings.volumeStoryRate, fetchAutomatically: true)
                
        mediaPlayer.attachPlayerView(self.view)
        
        self.mediaPlayer = mediaPlayer
        mediaPlayer.actionAtEnd = .action({ [weak self] in
            DispatchQueue.main.async {
                self?.updateState(.finished)
            }
        })
        
        self.view.preventsCapture = story.isForwardingDisabled && peerId != context.peerId
        
        var shouldBeResumedAfterBufferring = false
        
        statusDisposable.set((mediaPlayer.status |> deliverOnMainQueue).start(next: { [weak self] status in
            if case let .buffering(_, whilePlaying) = status.status {
                self?.bufferingPause()
                shouldBeResumedAfterBufferring = whilePlaying
            } else if shouldBeResumedAfterBufferring {
                self?.bufferingPlay()
                shouldBeResumedAfterBufferring = false
            }
        }))
        
    }
    
    override var statusSignal: Signal<MediaResourceStatus, NoError> {
        if let context = self.context, let mediaPlayer = mediaPlayer {
            if let media = self.statusMedia as? TelegramMediaFile {
                return combineLatest(context.account.postbox.mediaBox.resourceStatus(media.resource), mediaPlayer.status) |> map { resourceStatus, playerStatus in
                    switch resourceStatus {
                    case .Local:
                        return .Local
                    default:
                        switch playerStatus.status {
                        case .buffering:
                            return .Fetching(isActive: true, progress: 0)
                        default:
                            return .Local
                        }
                    }
                } |> distinctUntilChanged
            }
        }
        return .single(.Local)
    }
    
    deinit {
        statusDisposable.dispose()
    }
    
    override var duration: Double {
        let file = self.story?.media._asMedia() as? TelegramMediaFile
        return max(Double(file?.videoDuration ?? 5.0), 1)//max(Double(max(duration, Double(file?.videoDuration ?? 5))), 1.0)
    }
    
    override func restart() {
        super.restart()
        mediaPlayer?.seek(timestamp: 0)
    }
    override func mute() {
        super.mute()
        mediaPlayer?.setVolume(0)
    }
    override func unmute() {
        mediaPlayer?.setVolume(FastSettings.volumeStoryRate)
    }
    override func setVolume(_ volume: Float) {
        mediaPlayer?.setVolume(volume)
    }
    
    override func play() {
        super.play()
        mediaPlayer?.play()
    }
    override func pause() {
        super.pause()
        mediaPlayer?.pause()
    }
    override func appear(isMuted: Bool, volume: Float) {
        super.appear(isMuted: isMuted, volume: volume)
        mediaPlayer?.setVolume(isMuted ? 0 : volume)
    }
    override func disappear() {
        super.disappear()
        mediaPlayer?.pause()
        mediaPlayer?.seek(timestamp: 0)
    }

    required init(frame frameRect: NSRect) {
        self.view = MediaPlayerView()
        super.init(frame: frameRect)
        overlay.addSubview(view)
        self.view.frame = overlay.bounds
        self.view.setVideoLayerGravity(.resizeAspectFill)
    }
    
    
    override func seek(toProgress progress: Double) {
        let seek = self.duration * progress
        let result = min(duration * Double(progress), duration)

        self.mediaPlayer?.seek(timestamp: seek)
        
        guard let status = state.status else {
            return
        }
        switch status.status {
        case .playing:
            updateState(.playing(playbackStatus(.playing, generation: ProcessInfo.processInfo.systemUptime, timestamp: result, seekId: nextSeekdId())))
        case .paused:
            updateState(.paused(playbackStatus(.paused, generation: ProcessInfo.processInfo.systemUptime, timestamp: result, seekId: nextSeekdId())))
        case .buffering:
            break
        }
    }
    
    
    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        transition.updateFrame(view: view, frame: size.bounds)
    }
}
