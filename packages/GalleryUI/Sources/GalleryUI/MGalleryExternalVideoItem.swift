import TelegramCore
import TelegramMedia
import ObjcUtils
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices; import FoundationUtils
import Foundation
import TelegramContext
import TelegramUtils
import TelegramMediaImages

class MGalleryExternalVideoItem: MGalleryItem {
    let content: TelegramMediaWebpageLoadedContent
    let mediaImage: TelegramMediaImage
    private(set) var startTime: TimeInterval = 0
    private var playAfter = true
    private lazy var player = Platform.current.makeExternalVideoPlayer()
    private let buffering = Promise<Bool>()
    private var isPausedGlobalPlayer = false

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: CGSize) {
        var startTime: TimeInterval = 0
        guard case let .Loaded(content) = entry.webpage!.content else {
            fatalError("content for external video not found")
        }
        self.content = content
        _ = ObjcUtils._youtubeVideoId(fromText: content.embedUrl, originalUrl: content.url, startTime: &startTime)
        self.mediaImage = content.image!
        super.init(context, entry, pagerSize)
        self.startTime = startTime

        let loaded = path.get() |> distinctUntilChanged |> deliverOnMainQueue |> beforeNext { [weak self] path in
            guard let self, let player = self.player else { return }
            let value = ValuePromise<Bool>(ignoreRepeated: true)
            self.buffering.set(value.get())
            player.load(url: URL(string: path) ?? URL(fileURLWithPath: path)) { value.set($0) }
        }
        disposable.set(combineLatest(loaded, view.get() |> distinctUntilChanged(isEqual: { $0 === $1 }) |> deliverOnMainQueue).start(next: { [weak self] _, _ in
            guard let self, self.playAfter, let player = self.player else { return }
            self.playAfter = false
            player.play()
            if self.startTime > 0 { player.seek(seconds: self.startTime) }
        }))
    }

    override func toggleFullScreen() { player?.toggleFullScreen() }
    override func togglePlayerOrPause() { player?.togglePlayPause() }

    override var maxMagnify: CGFloat { min(pagerSize.width / sizeValue.width, pagerSize.height / sizeValue.height) }
    override var sizeValue: CGSize { CGSize(width: 1280, height: 720).fitted(pagerSize) }

    override func singleView() -> LoomHost { player?.host as? LoomHost ?? super.singleView() }

    override func appear(for view: PlatformHost?) {
        super.appear(for: view)
        pausepip()
        isPausedGlobalPlayer = GalleryHooks.shared.pauseGlobalAudio(context)
        playAfter = view !== player?.host || player?.play() != true
    }

    override func disappear(for view: PlatformHost?) {
        super.disappear(for: view)
        if isPausedGlobalPlayer { GalleryHooks.shared.resumeGlobalAudio(context) }
        if view === player?.host { player?.pause() }
        playAfter = false
    }

    override var status: Signal<MediaResourceStatus, NoError> {
        buffering.get() |> map { $0 ? .Fetching(isActive: true, progress: 0.8) : .Local }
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
