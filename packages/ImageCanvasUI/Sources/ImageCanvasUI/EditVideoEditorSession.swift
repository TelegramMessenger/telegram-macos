import QuartzCore
import AppAnalytics
import AVFoundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramMediaImages
import TelegramMedia
import TelegramTheme
import LoomAppKit; import FoundationUtils

final class EditVideoEditorSurfaceView: View {
    let playerLayer = AVPlayerLayer()
    var onWindowChange: ((Window?) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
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
    private let windowAttachment = EditVideoWindowAttachment()
    private var state: Value = .null
    private var videoSize: CGSize = .zero
    weak var modal: LoomScreenModal?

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
        videoSize = EditVideoRenderer.croppedSize(display: displaySize, spec: spec(includeQuality: false))
        publish()
    }

    deinit {
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        detach()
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
        let next: Value = .record([
            "videoWidth": .double(videoSize.width),
            "videoHeight": .double(videoSize.height),
            "muted": .bool(data.isMuted),
            "hasAudio": .bool(hasAudio),
            "playing": .bool(isPlaying),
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
        ])
        guard state != next else { return }
        state = next
        modal?.screen.handle("editorChanged", [next])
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

    private func renderOverlay() {
        guard data.hasPaint else {
            overlay = nil
            return
        }
        let size = displaySize.fitted(NSMakeSize(1920, 1920))
        let image = EditedImageData(originalUrl: data.originalUrl, paintings: data.paintings, entities: data.entities)
        overlay = image.videoPaintOverlay(size: size)
    }

    private func refreshPreview(seekTo seconds: Double? = nil) {
        let preview = spec(includeQuality: false)
        if preview.needsRender {
            item.videoComposition = EditVideoRenderer.videoComposition(for: asset, spec: preview, outputSize: nil, enhanceAt: data.trimStart)
        } else {
            item.videoComposition = nil
        }
        videoSize = EditVideoRenderer.croppedSize(display: displaySize, spec: preview)
        if !isPlaying {
            seekExact(seconds ?? currentTime)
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
        publish()
    }

    private func pause() {
        player.pause()
        publish()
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

    func toggleMute() {
        data.isMuted.toggle()
        player.isMuted = data.isMuted
        if data.isMuted {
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

    private func openAdjustment(_ id: String, arguments: () -> [String: Any]) {
        guard let window = windowAttachment.window, let still = EditVideoExport.still(asset, at: currentTime),
              let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return }
        pause()
        var native = arguments()
        native["still"] = still
        native["size"] = EditVideoWindowAttachment.size(for: window)
        native["analyticsContext"] = editorAnalytics
        if let editor = LoomScreens.modal(id, environment: base, native: native) {
            LoomScreens.present(editor, for: window, style: .fade.animated(false))
        }
    }

    func openCrop() {
        openAdjustment("media.video_crop") {
            let completion: (EditVideoOrientation, CGRect?) -> Void = { [weak self] orientation, crop in
                self?.data.orientation = orientation
                self?.data.crop = crop
                self?.refreshPreview()
            }
            var native: [String: Any] = ["orientation": data.orientation, "completion": completion]
            if let crop = data.crop { native["crop"] = crop }
            return native
        }
    }

    func openPaint() {
        guard let window = windowAttachment.window, let still = EditVideoExport.still(asset, at: currentTime) else {
            return
        }
        pause()
        guard let environment = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()),
              let editor = LoomScreens.modal("media.image_canvas", environment: environment, account: context, native: [
            "image": still, "actions": data.paintings, "entities": data.entities,
            "updated": { [weak self] (paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) in
                self?.data.paintings = paintings
                self?.data.entities = entities
                self?.renderOverlay()
                self?.refreshPreview()
            },
            "options": EditImageCanvasOptions(alone: true, analyticsContext: editorAnalytics)
        ]) else {
            return
        }
        LoomScreens.present(editor, for: window, style: .fade.animated(false))
    }

    func openTools() {
        openAdjustment("media.video_tools") {
            let completion: ([EditVideoTool: Int], EditVideoTint) -> Void = { [weak self] tools, tint in
                self?.data.tools = tools
                self?.data.tint = tint
                self?.refreshPreview()
            }
            return ["spec": spec(includeQuality: false), "completion": completion]
        }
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
        let info = PendingVideoRenderInfo(duration: data.trimEnd - data.trimStart, dimensions: EditVideoExport.outputDimensions(spec, display: displaySize), hasAudio: EditVideoExport.trimmedComposition(spec)?.tracks(withMediaType: .audio).isEmpty == false, frame: {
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
        surface.playerLayer.player = player
        surface.onWindowChange = { [weak self] window in
            self?.attach(window)
        }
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
        var startBeforeTrim = data.trimStart
        timeline.onBeginTrimming = { [weak self] in
            guard let self else { return }
            startBeforeTrim = self.data.trimStart
            self.pause()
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
            if self.data.trimStart != startBeforeTrim, (self.data.tools[.enhance] ?? 0) > 0 {
                self.refreshPreview(seekTo: self.data.trimStart)
            } else {
                self.publish()
            }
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
                self.publish()
            }
        }
    }

    private func attach(_ window: Window?) {
        if windowAttachment.window === window { return }
        detach()
        guard let window else { return }
        presentationActive = true
        windowAttachment.attach(window, modal: { [weak self] in self?.modal },
            onResize: { [weak self] in self?.updateThumbnailsIfNeeded() })
        window.set(handler: { [weak self, weak window] _ -> KeyHandlerResult in
            if window?.hasEditableTextResponder == true { return .invokeNext }
            self?.togglePlay()
            return .invoked
        }, with: windowAttachment.keyOwner, for: .Space, priority: .modal)
        updateThumbnailsIfNeeded()
        if isGif {
            play()
        }
    }

    func detach() {
        presentationActive = false
        isSeeking = false
        resumeAfterSeek = false
        timeline.cancelThumbnails()
        pauseSyncingTimeline()
        windowAttachment.detach()
    }

    static func make(context: (any AccountContextProtocol)?, url: URL, edited: EditedVideoData?, analyticsContext: AnalyticsContext?, size: NSSize? = nil, onCancelled: (() -> Void)?, completion: @escaping (URL, EditedVideoData?) -> Void) -> LoomScreenConfiguration {
        let session = EditVideoEditorSession(context: context, url: url, edited: edited, onCancelled: onCancelled, completion: completion)
        session.analyticsContext = analyticsContext
        let libraries = LoomLibraries([LoomTelegramLibraries.videoTrim])
        session.trimBinding.install(on: libraries)
        let media: LoomNativeControlFactory = { element, _ in
            switch element.style.image {
            case "videoEditor:player":
                return ImageCanvasNativeControl(session.makeSurface())
            default:
                return nil
            }
        }

        let modal = makeEditVideoModal(analyticsContext: analyticsContext) { screen, modal in
            session.modal = modal
            screen.onPublish = { value in
                switch value.asString {
                case "play": session.togglePlay()
                case "mute": session.toggleMute()
                case "crop": session.openCrop()
                case "paint": session.openPaint()
                case "tools": session.openTools()
                default:
                    if case let .record(fields) = value, let id = fields["quality"]?.asString { session.setQuality(id) }
                }
            }
        }

        let modalSize = size ?? EditVideoWindowAttachment.size(for: context?.window) ?? NSMakeSize(720, 600)
        return LoomScreenConfiguration(
            state: ["editor": session.state],
            libraries: libraries,
            media: media,
            images: session.trimBinding,
            modal: modal,
            meta: editorSizeMeta(modalSize),
            onResult: { value in
                if value == .string("finish") { session.finish() }
                if value == .string("cancelled") { session.cancelled() }
            },
            onClose: session.detach
        )
    }
}
