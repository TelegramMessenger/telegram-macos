import Cocoa
import AppAnalytics
import AVFoundation
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import VideoTrimming
import TelegramTheme
import TGUIKit

final class EditVideoEditorSurfaceView: View {
    let playerView = EditVideoPlayerView(frame: .zero)
    let videoControl = Control()
    let playButton = ImageButton()
    var videoSize: NSSize = NSMakeSize(16, 9) {
        didSet { needsLayout = true }
    }
    var onWindowChange: ((Window?) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        playButton.set(image: editVideoPlayButtonImage, for: .Normal)
        playButton.autohighlight = false
        playButton.scaleOnClick = true
        _ = playButton.sizeToFit(.zero, NSMakeSize(60, 60), thatFit: true)
        playButton.setAccessibilityLabel(L.voiceOver.commonPlay)
        videoControl.setAccessibilityLabel(L.voiceOver.commonPlay)
        addSubview(playerView)
        addSubview(videoControl)
        addSubview(playButton)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updatePlaying(_ isPlaying: Bool) {
        playButton.isHidden = isPlaying
        videoControl.setAccessibilityLabel(isPlaying ? L.voiceOver.commonPause : L.voiceOver.commonPlay)
    }

    override func layout() {
        super.layout()
        let fitted = videoSize.aspectFitted(NSMakeSize(max(1, frame.width), max(1, frame.height)))
        playerView.frame = NSMakeRect(floor((frame.width - fitted.width) / 2.0), floor((frame.height - fitted.height) / 2.0), fitted.width, fitted.height)
        videoControl.frame = playerView.frame
        playButton.setFrameOrigin(NSMakePoint(floor(playerView.frame.midX - playButton.frame.width / 2.0), floor(playerView.frame.midY - playButton.frame.height / 2.0)))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
    }
}

private final class EditVideoEditorViewControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

final class EditVideoEditorSession {
    private let context: (any AccountContextProtocol)?
    private let asset: AVURLAsset
    let duration: Double
    let hasAudio: Bool
    private let displaySize: NSSize
    private let initialData: EditedVideoData?
    private(set) var data: EditedVideoData
    private var overlay: CGImage?
    private let completion: (URL, EditedVideoData?) -> Void
    private let onCancelled: (() -> Void)?
    var analyticsContext: AnalyticsContext?
    private let item: AVPlayerItem
    private let player: AVPlayer
    private var endObserver: NSObjectProtocol?
    let timeline = VideoTrimTimeline(id: "scrubber")
    private(set) lazy var trimBinding = VideoTrimLoomBinding(timelines: [timeline])
    private var playbackSync: VideoTrimPlaybackSync?
    private var presentationActive = false
    private var isClosing = false
    private var resumeAfterSeek = false
    private var isSeeking = false
    private let keyOwner = NSObject()
    private weak var attachedWindow: Window?
    private var resizeObserver: NSObjectProtocol?
    private let state: ValuePromise<Value>
    weak var surface: EditVideoEditorSurfaceView?
    weak var modal: LoomModalController?

    init(context: (any AccountContextProtocol)?, url: URL, edited: EditedVideoData?, onCancelled: (() -> Void)?, completion: @escaping (URL, EditedVideoData?) -> Void) {
        let originalUrl = edited?.originalUrl ?? url
        let asset = AVURLAsset(url: originalUrl)
        let seconds = CMTimeGetSeconds(asset.duration)
        let duration = seconds.isFinite ? max(0, seconds) : 0
        self.context = context
        self.asset = asset
        self.duration = duration
        self.hasAudio = !asset.tracks(withMediaType: .audio).isEmpty
        self.displaySize = EditVideoExport.displaySize(of: originalUrl)
        self.initialData = edited
        var data = edited ?? EditedVideoData(originalUrl: originalUrl, trimStart: 0, trimEnd: duration)
        data.trimStart = min(duration, max(0, data.trimStart))
        data.trimEnd = min(duration, data.trimEnd)
        if data.trimEnd <= data.trimStart {
            data.trimEnd = duration
        }
        self.data = data
        self.item = AVPlayerItem(asset: asset)
        self.player = AVPlayer(playerItem: item)
        self.completion = completion
        self.onCancelled = onCancelled
        self.state = ValuePromise(.null, ignoreRepeated: true)
        player.isMuted = data.isMuted
        player.actionAtItemEnd = .pause
        renderOverlay()
        applyRange()
        seekExact(data.trimStart)
        configureTimeline()
        playbackSync = VideoTrimPlaybackSync(player: player, timeline: timeline, time: { [weak self] in
            return self?.currentTime ?? 0
        }, isActive: { [weak self] in
            guard let self else { return false }
            return self.presentationActive && !self.isClosing && !self.isSeeking
        })
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.handlePlaybackEnd()
        }
        publish()
    }

    deinit {
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        detach()
    }

    var stateSignal: Signal<Value, NoError> {
        state.get()
    }

    private var isGif: Bool {
        return data.isMuted && hasAudio
    }

    private var isPlaying: Bool {
        return player.rate != 0
    }

    private var currentTime: Double {
        let seconds = CMTimeGetSeconds(player.currentTime())
        return seconds.isFinite ? seconds : data.trimStart
    }

    private func publish() {
        state.set(.record([
            "muted": .bool(data.isMuted),
            "hasAudio": .bool(hasAudio),
            "hasCropRect": .bool(data.crop != nil),
            "degrees": .int(data.orientation.degrees),
            "mirrored": .bool(data.orientation.mirrored),
            "paintingCount": .int(data.paintings.count),
            "entityCount": .int(data.entities.count),
            "toolValues": .list(data.tools.values.map(Value.int)),
            "shadowsColor": data.tint.shadowsColor.map { .int(Int($0)) } ?? .null,
            "highlightsColor": data.tint.highlightsColor.map { .int(Int($0)) } ?? .null,
            "trimmed": .bool(data.isTrimmed(duration: duration)),
            "changedFromInitial": initialData.map { .bool(data != $0) } ?? .null,
            "selectedQuality": data.quality.map { .int($0.rawValue) } ?? .null,
            "bestQuality": .int(EditVideoQuality.bestAvailable(for: displaySize).rawValue),
            "levels": .list(EditVideoQuality.allCases.map { .record(["id": .int($0.rawValue), "resolution": .int($0.resolution)]) }),
        ]))
    }

    private func spec(includeQuality: Bool) -> EditVideoRenderSpec {
        return EditVideoRenderSpec(url: data.originalUrl, trimStart: data.trimStart, trimEnd: data.trimEnd, isMuted: isGif, tools: data.tools, tint: data.tint, orientation: data.orientation, crop: data.crop, overlay: overlay, quality: includeQuality ? data.quality : nil)
    }

    private func time(_ seconds: Double) -> CMTime {
        return CMTime(seconds: seconds, preferredTimescale: 600)
    }

    private func seekExact(_ seconds: Double) {
        player.seek(to: time(seconds), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func still(at seconds: Double) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        return try? generator.copyCGImage(at: time(seconds), actualTime: nil)
    }

    private func renderOverlay() {
        guard data.hasPaint else {
            overlay = nil
            return
        }
        let size = displaySize.fitted(NSMakeSize(1920, 1920))
        guard let base = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
        }, scale: 1.0) else {
            overlay = nil
            return
        }
        let image = EditedImageData(originalUrl: data.originalUrl, paintings: data.paintings, entities: data.entities)
        overlay = image.makeImage(base, interface: false)
    }

    private func refreshPreview() {
        let preview = spec(includeQuality: false)
        if preview.needsRender {
            item.videoComposition = EditVideoRenderer.videoComposition(for: asset, spec: preview, outputSize: nil, enhanceAt: data.trimStart)
        } else {
            item.videoComposition = nil
        }
        surface?.videoSize = EditVideoRenderer.croppedSize(display: displaySize, spec: preview)
        if !isPlaying {
            seekExact(currentTime)
        }
        publish()
    }

    func play() {
        guard presentationActive, !isClosing, duration.isFinite, duration > 0 else {
            return
        }
        let current = currentTime
        if current < data.trimStart || current >= data.trimEnd - 0.5 {
            seekExact(data.trimStart)
            timeline.setPosition(data.trimStart)
        }
        player.play()
        surface?.updatePlaying(true)
    }

    private func pause() {
        player.pause()
        surface?.updatePlaying(false)
    }

    private func pauseSyncingTimeline() {
        pause()
        timeline.setPosition(currentTime)
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    private func applyRange() {
        item.forwardPlaybackEndTime = data.trimEnd < duration - 0.01 ? time(data.trimEnd) : .invalid
    }

    private func handlePlaybackEnd() {
        guard presentationActive, !isClosing else { return }
        if isGif {
            seekExact(data.trimStart)
            player.play()
        } else {
            pause()
            seekExact(data.trimStart)
            timeline.setPosition(data.trimStart)
        }
    }

    func toggleMute(_ origin: NSView?, storyAttachment: Bool) {
        data.isMuted.toggle()
        player.isMuted = data.isMuted
        if data.isMuted {
            if let view = origin as? LoomView, let mute = view.element(id: "mute") {
                LoomPlainTooltip.present(for: view, text: L.editVideo.controllerMutedTooltip, rect: view.rect(of: mute), absorbsUnhandledClicks: true)
            } else if !storyAttachment, let origin {
                LoomPlainTooltip.present(for: origin, text: L.editVideo.controllerMutedTooltip)
            }
            play()
        }
        publish()
    }

    func setQuality(_ id: String) {
        guard !isGif else { return }
        data.quality = id == "auto" ? nil : Int(id).flatMap(EditVideoQuality.init(rawValue:))
        publish()
    }

    private var editorAnalytics: AnalyticsContext {
        analyticsContext ?? Analytics.shared.unresolvedContext()
    }

    func openCrop() {
        guard let window = attachedWindow,
              let still = still(at: currentTime),
              let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else {
            return
        }
        pause()
        let completion: (EditVideoOrientation, CGRect?) -> Void = { [weak self] orientation, crop in
            self?.data.orientation = orientation
            self?.data.crop = crop
            self?.refreshPreview()
        }
        var native: [String: Any] = [
            "still": still,
            "orientation": data.orientation,
            "analyticsContext": editorAnalytics,
            "completion": completion,
        ]
        if let crop = data.crop {
            native["crop"] = crop
        }
        guard let editor = LoomScreens.modal("media.video_crop", environment: base, native: native) else {
            return
        }
        showModal(with: editor, for: window, animated: false, animationType: .alpha)
    }

    func openPaint() {
        guard let window = attachedWindow, let still = still(at: currentTime) else {
            return
        }
        pause()
        guard let editor = EditImageCanvasController(
            image: still,
            actions: data.paintings,
            entities: data.entities,
            context: context,
            updatedImage: { [weak self] paintings, entities in
                self?.data.paintings = paintings
                self?.data.entities = entities
                self?.renderOverlay()
                self?.refreshPreview()
            },
            closeHandler: {},
            alone: true,
            options: EditImageCanvasOptions(
                initialTool: nil,
                alone: true,
                analyticsContext: editorAnalytics
            )
        ) else {
            return
        }
        showModal(with: editor, for: window, animated: false, animationType: .alpha)
    }

    func openTools() {
        guard let window = attachedWindow,
              let still = still(at: currentTime),
              let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else {
            return
        }
        pause()
        let completion: ([EditVideoTool: Int], EditVideoTint) -> Void = { [weak self] tools, tint in
            self?.data.tools = tools
            self?.data.tint = tint
            self?.refreshPreview()
        }
        guard let editor = LoomScreens.modal("media.video_tools", environment: base, native: [
            "still": still,
            "spec": spec(includeQuality: false),
            "analyticsContext": editorAnalytics,
            "completion": completion,
        ]) else {
            return
        }
        showModal(with: editor, for: window, animated: false, animationType: .alpha)
    }

    private func updateThumbnailsIfNeeded() {
        guard presentationActive, !isClosing, duration.isFinite, duration > 0 else { return }
        timeline.requestThumbnails(asset: asset, displaySize: displaySize) { asset, composition, size, count in
            generateVideoScrubberThumbs(for: asset, composition: composition, size: size, count: count, gradually: true, blur: true)
        }
    }

    func finish() {
        guard !isClosing else {
            return
        }
        isClosing = true
        pauseSyncingTimeline()
        if !data.hasChanges(duration: duration) {
            completion(data.originalUrl, nil)
            return
        }
        let spec = self.spec(includeQuality: true)
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "edited_video_\(Int64.random(in: 0 ... Int64.max)).mp4")
        let info = PendingVideoRenderInfo(duration: data.trimEnd - data.trimStart, dimensions: EditVideoExport.outputDimensions(spec, display: displaySize), hasAudio: hasAudio && !data.isMuted, frame: {
            return EditVideoExport.frame(spec, maxSide: 800).flatMap(editedVideoFrameData)
        })
        let useStreamingWriter = context?.appConfiguration.data?["macos_killswitch_disable_chat_streaming_video_writer"] == nil
        PendingVideoRenders.shared.add(path: url.path, info: info, rendering: EditVideoExport.exportProgressively(spec, to: url, useStreamingWriter: useStreamingWriter))
        completion(url, data)
    }

    func cancelled() {
        guard !isClosing else {
            return
        }
        isClosing = true
        pauseSyncingTimeline()
        onCancelled?()
    }

    func makeSurface() -> EditVideoEditorSurfaceView {
        let surface = EditVideoEditorSurfaceView(frame: .zero)
        surface.playerView.playerLayer.player = player
        surface.videoControl.set(handler: { [weak self] _ in
            self?.togglePlay()
        }, for: .Click)
        surface.playButton.set(handler: { [weak self] _ in
            self?.play()
        }, for: .Click)
        surface.onWindowChange = { [weak self] window in
            self?.attach(window)
        }
        surface.updatePlaying(false)
        self.surface = surface
        refreshPreview()
        return surface
    }

    private func configureTimeline() {
        timeline.onWidthChange = { [weak self] in
            self?.updateThumbnailsIfNeeded()
        }
        timeline.minimumDuration = EditVideoExport.minimumTrimDuration
        timeline.isTrimmingEnabled = duration >= EditVideoExport.minimumTrimmableDuration
        timeline.update(duration: duration, trimStart: data.trimStart, trimEnd: data.trimEnd, position: data.trimStart)
        timeline.onBeginTrimming = { [weak self] in
            self?.pause()
        }
        timeline.onTrim = { [weak self] start, end, isEnd in
            guard let self = self, self.presentationActive, !self.isClosing else {
                return
            }
            self.data.trimStart = start
            self.data.trimEnd = end
            self.seekExact(isEnd ? end : start)
        }
        timeline.onEndTrimming = { [weak self] in
            guard let self = self, self.presentationActive, !self.isClosing else {
                return
            }
            self.applyRange()
            self.timeline.update(duration: self.duration, trimStart: self.data.trimStart, trimEnd: self.data.trimEnd, position: self.currentTime)
            self.publish()
            if self.isGif {
                self.play()
            }
        }
        timeline.onBeginSeeking = { [weak self] in
            guard let self = self, self.presentationActive, !self.isClosing else {
                return
            }
            if !self.isSeeking {
                self.isSeeking = true
                self.resumeAfterSeek = self.isPlaying
                self.pause()
            }
        }
        timeline.onSeek = { [weak self] position in
            guard let self = self, self.presentationActive, !self.isClosing else {
                return
            }
            self.seekExact(position)
        }
        timeline.onEndSeeking = { [weak self] in
            guard let self = self, self.presentationActive, !self.isClosing else {
                return
            }
            self.isSeeking = false
            if self.resumeAfterSeek {
                self.player.play()
                self.surface?.updatePlaying(true)
            }
        }
    }

    private func attach(_ window: Window?) {
        if attachedWindow === window { return }
        detach()
        guard let window else { return }
        attachedWindow = window
        presentationActive = true
        resize(window)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.resize(window)
            self.updateThumbnailsIfNeeded()
        }
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.togglePlay()
            return .invoked
        }, with: keyOwner, for: .Space, priority: .modal)
        updateThumbnailsIfNeeded()
        if isGif {
            play()
        }
    }

    private func resize(_ window: Window) {
        guard let size = window.contentView?.frame.size, size.width > 80, size.height > 80 else { return }
        modal?.modal?.resize(with: NSMakeSize(size.width - 80, size.height - 80), animated: false)
    }

    func detach() {
        presentationActive = false
        isSeeking = false
        resumeAfterSeek = false
        timeline.cancelThumbnails()
        pauseSyncingTimeline()
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        attachedWindow?.removeAllHandlers(for: keyOwner)
        attachedWindow = nil
    }
}

enum EditVideoEditorLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let meta: [String: Value]
        let onClose: () -> Void
        let session: EditVideoEditorSession
    }

    static func make(context: (any AccountContextProtocol)?, url: URL, edited: EditedVideoData?, analyticsContext: AnalyticsContext?, size: NSSize? = nil, storyAttachment: Bool = false, onCancelled: (() -> Void)?, completion: @escaping (URL, EditedVideoData?) -> Void) -> Screen {
        let session = EditVideoEditorSession(context: context, url: url, edited: edited, onCancelled: onCancelled, completion: completion)
        session.analyticsContext = analyticsContext
        let libraries = LoomLibraries([LoomTelegramLibraries.videoEditor, LoomTelegramLibraries.videoTrim])
        session.trimBinding.install(on: libraries)
        libraries.implementSource("videoEditor.state") { _, _, update in
            let disposable = session.stateSignal.start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("videoEditor.mute") { _, call in
            session.toggleMute(call.origin as? NSView, storyAttachment: storyAttachment)
        }
        libraries.implementAction("videoEditor.quality") { args, _ in
            session.setQuality(args.first?.text ?? "auto")
        }
        libraries.implementAction("videoEditor.crop") { _, _ in
            session.openCrop()
        }
        libraries.implementAction("videoEditor.paint") { _, _ in
            session.openPaint()
        }
        libraries.implementAction("videoEditor.tools") { _, _ in
            session.openTools()
        }
        libraries.implementAction("videoEditor.finish") { _, _ in
            session.finish()
        }
        libraries.implementAction("videoEditor.cancelled") { _, _ in
            session.cancelled()
        }

        let media: LoomNativeControlFactory = { element, _ in
            switch element.style.image {
            case "videoEditor:player":
                return EditVideoEditorViewControl(view: session.makeSurface())
            default:
                return nil
            }
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, modalSize in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: modalSize)
            screen.analyticsContext = analyticsContext
            modal.analyticsContext = analyticsContext
            session.modal = modal
            return modal
        }

        let modalSize = size ?? EditVideoCropLoomLibrary.initialModalSize()
        return Screen(
            libraries: libraries,
            media: media,
            images: session.trimBinding,
            modal: modal,
            meta: [
                "width": .double(Double(modalSize.width)),
                "height": .double(Double(modalSize.height)),
            ],
            onClose: {
                session.detach()
            },
            session: session
        )
    }
}
