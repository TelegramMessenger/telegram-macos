import TelegramCore
import TelegramMedia
import ObjcUtils
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices; import FoundationUtils
import AVFoundation
import AVKit
import TelegramContext
import TelegramUtils
import TelegramMediaImages

private final class GAVPlayer: AVPlayer {
    var bufferingValue = ValuePromise<Bool>(true, ignoreRepeated: true)
    private var itemObservations: [NSKeyValueObservation] = []

    override init(url: URL) { super.init(url: url) }
    override init() { super.init() }

    override init(playerItem item: AVPlayerItem?) {
        super.init(playerItem: item)
        NotificationCenter.default.addObserver(self, selector: #selector(playerDidEnd(_:)), name: .AVPlayerItemDidPlayToEndTime, object: item)
        if let item {
            let update: (AVPlayerItem) -> Void = { [weak self] item in
                self?.bufferingValue.set(!item.isPlaybackLikelyToKeepUp)
            }
            itemObservations = [
                item.observe(\.isPlaybackBufferEmpty, options: [.new]) { item, _ in update(item) },
                item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { item, _ in update(item) },
                item.observe(\.isPlaybackBufferFull, options: [.new]) { item, _ in update(item) }
            ]
        }
    }

    @objc private func playerDidEnd(_: Notification) {
        seek(to: CMTime(seconds: 0, preferredTimescale: 1000000000))
    }
    
    deinit {
        itemObservations.forEach { $0.invalidate() }
        NotificationCenter.default.removeObserver(self)
    }
}

class VideoPlayerView: AVPlayerView {
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); updateLayout() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); updateLayout() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); updateLayout() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); updateLayout() }
    override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); updateLayout() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateLayout() }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); updateLayout() }
    override func layout() { super.layout(); updateLayout() }

    private func updateLayout() {
        guard let controls = firstDescendant(subviews, \.subviews, where: { $0.className == "AVMovableView" }) else { return }
        controls._change(opacity: _mouseInside() ? 1 : 0, animated: true)
    }
}

class MGalleryExternalVideoItem: MGalleryItem {
    let content: TelegramMediaWebpageLoadedContent
    let mediaImage: TelegramMediaImage
    private(set) var startTime: TimeInterval = 0
    private var playAfter = true
    private let _playerItem = Promise<GAVPlayer>()
    private var _cachedView: VideoPlayerView?
    private var isPausedGlobalPlayer = false

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        var startTime: TimeInterval = 0
        guard case let .Loaded(content) = entry.webpage!.content else {
            fatalError("content for external video not found")
        }
        self.content = content
        _ = ObjcUtils._youtubeVideoId(fromText: content.embedUrl, originalUrl: content.url, startTime: &startTime)
        self.mediaImage = content.image!
        super.init(context, entry, pagerSize)
        self.startTime = startTime

        _playerItem.set((path.get() |> distinctUntilChanged |> deliverOnMainQueue) |> map { path in
            GAVPlayer(url: URL(string: path) ?? URL(fileURLWithPath: path))
        })
        disposable.set(combineLatest(_playerItem.get() |> deliverOnMainQueue, view.get() |> distinctUntilChanged |> deliverOnMainQueue |> map { $0 as! AVPlayerView }).start(next: { [weak self] player, view in
            guard let self else { return }
            view.player = player
            if self.playAfter {
                self.playAfter = false
                player.play()
                if self.startTime > 0 {
                    player.seek(to: CMTimeMake(value: Int64(self.startTime * 1000.0), timescale: 1000))
                }
            }
        }))
    }

    override func toggleFullScreen() {
        guard let view = _cachedView,
              let controls = firstDescendant(view.subviews, \.subviews, where: { $0.className == "AVMovableView" }),
              let button = controls.subviews.first?.subviews.first?.subviews.first?.subviews.last?.subviews.first?.subviews.last as? NSButton else { return }
        button.performClick(self)
    }

    override func togglePlayerOrPause() {
        guard let player = _cachedView?.player else { return }
        if player.rate == 0 { player.play() } else { player.pause() }
    }

    override var maxMagnify: CGFloat { min(pagerSize.width / sizeValue.width, pagerSize.height / sizeValue.height) }
    override var sizeValue: NSSize { NSMakeSize(1280, 720).fitted(pagerSize) }

    override func singleView() -> LoomHost {
        let view = _cachedView ?? VideoPlayerView()
        view.showsFullScreenToggleButton = true
        view.showsFrameSteppingButtons = true
        view.controlsStyle = .floating
        view.autoresizingMask = []
        view.autoresizesSubviews = false
        _cachedView = view
        return view
    }

    override func appear(for view: PlatformHost?) {
        super.appear(for: view)
        pausepip()
        isPausedGlobalPlayer = GalleryHooks.shared.pauseGlobalAudio(context)
        if let player = (view as? AVPlayerView)?.player {
            player.play()
            playAfter = false
        } else {
            playAfter = true
        }
    }

    override func disappear(for view: PlatformHost?) {
        super.disappear(for: view)
        if isPausedGlobalPlayer { GalleryHooks.shared.resumeGlobalAudio(context) }
        (view as? VideoPlayerView)?.player?.pause()
        playAfter = false
    }

    override var status: Signal<MediaResourceStatus, NoError> {
        _playerItem.get() |> mapToSignal { value in
            value.bufferingValue.get() |> map { $0 ? .Fetching(isActive: true, progress: 0.8) : .Local }
        }
    }

    override func releaseResources() { releaseRequestedImage() }

    override func request(immediately: Bool) {
        super.request(immediately: immediately)
        guard !hasRequested else { return }
        hasRequested = true
        let webpage = entry.webpage!
        let signal = chatMessagePhoto(account: context.account, imageReference: .webPage(webPage: WebpageReference(webpage), media: mediaImage), scale: System.backingScale)
        if case let .Loaded(content) = webpage.content { _ = sharedVideoLoader.fetch(for: content).start() }
        path.set((sharedVideoLoader.status(for: content) |> `catch` { _ in .complete() } |> mapToSignal { if case let .loaded(video) = $0 { return .single(video.stream) }; return .complete() }) |> deliverOnMainQueue)
        publishBackingPreview(renderVideoPreview(signal, size: sizeValue))
        fetch()
    }

    override func fetch() {
        fetching.set(sharedVideoLoader.fetch(for: content).start())
    }
}

private func firstDescendant<Node>(_ nodes: [Node], _ children: KeyPath<Node, [Node]>, where matches: (Node) -> Bool) -> Node? {
    nodes.reduce(nil) { $0 ?? (matches($1) ? $1 : firstDescendant($1[keyPath: children], children, where: matches)) }
}
