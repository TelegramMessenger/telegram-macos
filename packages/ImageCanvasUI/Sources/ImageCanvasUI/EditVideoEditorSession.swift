import Foundation
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import TelegramMedia
import FoundationUtils

final class EditVideoEditorSurfaceView: LoomHostView {
    var playerLayer: LoomHostLayer? {
        didSet { (playerLayer as? LoomPlatformLayer).map { layer?.addSublayer($0) } }
    }
    var onWindowChange: ((HandlerWindow?) -> Void)?
    override func viewDidHide() { onWindowChange?(nil) }
    override func viewDidUnhide() { onWindowChange?(window as? HandlerWindow) }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        withoutLayerActions { playerLayer?.frame = bounds }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(isHiddenOrHasHiddenAncestor ? nil : window as? HandlerWindow)
    }
}

final class EditVideoEditorSession: LoomScreenLibrary {
    private let context: (any AccountContextProtocol)?
    let duration: Double
    private let mediaInfo: PlatformMediaInfo?
    var hasAudio: Bool { mediaInfo?.hasAudio == true }
    private let displaySize: NSSize
    private let initialData: EditedVideoData?
    private(set) var data: EditedVideoData
    private var overlay: LoomPixelImage?
    private let completion: (URL, EditedVideoData?) -> Void
    private let onCancelled: (() -> Void)?
    private let editorAnalytics: AnalyticsContext
    private let player: PlatformMediaPlayer?
    private var endObserver: PlatformObservation?
    let timeline = VideoTrimTimeline(id: "scrubber")
    private(set) lazy var trimBinding = VideoTrimLoomBinding(timelines: [timeline])
    private var playbackSync: VideoTrimPlaybackSync?
    private var isClosing = false
    private var resumeAfterSeek = false
    private var isSeeking = false
    private let windowAttachment = EditVideoWindowAttachment()
    private var state: Value = .null
    private var videoSize: CGSize = .zero
    weak var modal: LoomScreenModal?

    init(context: (any AccountContextProtocol)?, url: URL, edited: EditedVideoData?, info: PlatformMediaInfo?, analytics: AnalyticsContext = Analytics.shared.unresolvedContext(), onCancelled: (() -> Void)?, completion: @escaping (URL, EditedVideoData?) -> Void) {
        let originalUrl = edited?.originalUrl ?? url
        let duration = info?.duration ?? 0
        self.context = context
        self.editorAnalytics = analytics
        self.duration = duration
        self.mediaInfo = info
        self.displaySize = EditVideoExport.displaySize(info)
        self.initialData = edited
        var data = edited ?? EditedVideoData(originalUrl: originalUrl, trimStart: 0, trimEnd: duration)
        data.trimStart = min(duration, max(0, data.trimStart))
        data.trimEnd = min(duration, data.trimEnd)
        if data.trimEnd <= data.trimStart {
            data.trimEnd = duration
        }
        self.data = data
        self.player = Platform.current.mediaEditing?.makeCompositionPlayer() ?? Platform.current.makeMediaPlayer()
        self.completion = completion
        self.onCancelled = onCancelled
        player?.setAspectFill(false)
        player?.load(.url(originalUrl))
        player?.isMuted = data.isMuted
        renderOverlay()
        applyRange()
        seekExact(data.trimStart)
        configureTimeline()
        if let player {
            playbackSync = VideoTrimPlaybackSync(player: player.underlyingPlayer, timeline: timeline, time: { [weak self] in
                self?.currentTime ?? 0
            }, isActive: { [weak self] in
                self.map { $0.isActive && !$0.isSeeking } ?? false
            })
            endObserver = player.observeDidPlayToEnd { [weak self] in self?.handlePlaybackEnd() }
        }
        videoSize = EditVideoRenderer.croppedSize(display: displaySize, spec: spec(includeQuality: false))
        publish()
    }

    deinit {
        endObserver?.cancel()
        detach()
    }

    private var isActive: Bool { windowAttachment.window != nil && !isClosing }

    private var isGif: Bool {
        return data.isMuted && hasAudio
    }

    private var isPlaying: Bool {
        return player?.isPlaying == true
    }

    private var currentTime: Double {
        player?.currentTime ?? data.trimStart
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

    private func seekExact(_ seconds: Double) {
        player?.seek(to: seconds, tolerance: 0, completion: nil)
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
        videoSize = EditVideoRenderer.croppedSize(display: displaySize, spec: preview)
        let composition = preview.needsRender ? EditVideoRenderer.videoComposition(for: .url(data.originalUrl), spec: preview, renderSize: videoSize, preview: true) : nil
        player?.setVideoComposition(composition)
        if !isPlaying {
            seekExact(seconds ?? currentTime)
        }
        publish()
    }

    func play() {
        guard isActive, duration.isFinite, duration > 0 else {
            return
        }
        let current = currentTime
        if current < data.trimStart || current >= data.trimEnd - 0.5 {
            seekExact(data.trimStart)
            timeline.setPosition(data.trimStart)
        }
        player?.play()
        publish()
    }

    private func pause() {
        player?.pause()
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
        player?.setForwardEndTime(data.trimEnd < duration - 0.01 ? data.trimEnd : nil)
    }

    private func handlePlaybackEnd() {
        guard isActive else { return }
        if isGif {
            seekExact(data.trimStart)
            player?.play()
        } else {
            pause()
            seekExact(data.trimStart)
            timeline.setPosition(data.trimStart)
        }
    }

    func toggleMute() {
        data.isMuted.toggle()
        player?.isMuted = data.isMuted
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

    private func open(_ id: String, context: (any AccountContextProtocol)? = nil, state: (CGSize) -> [String: Value], _ host: (LoomPixelImage) -> LoomScreenLibrary) {
        guard let window = windowAttachment.window, let still = EditVideoExport.still(data.originalUrl, at: currentTime) else { return }
        pause()
        let size = EditVideoWindowAttachment.size(for: window) ?? NSMakeSize(720, 600)
        guard let editor = makeMediaEditor(id, context: context, state: state(size), host: host(still), analytics: editorAnalytics) as? LoomScreenModal else { return }
        LoomScreens.present(editor, for: window, style: .fade.animated(false))
    }

    func openCrop() {
        open("media.video_crop", state: editorSize) {
            EditVideoCropImages.preview($0, orientation: data.orientation, crop: data.crop) { [weak self] orientation, crop in
                self?.data.orientation = orientation
                self?.data.crop = crop
                self?.refreshPreview()
            }
        }
    }

    func openPaint() {
        open("media.image_canvas", context: context, state: { _ in ["alone": true] }) {
            EditImageCanvasSession(image: $0, actions: data.paintings, entities: data.entities, context: context, updatedImage: { [weak self] paintings, entities in
                self?.data.paintings = paintings
                self?.data.entities = entities
                self?.renderOverlay()
                self?.refreshPreview()
            }, closeHandler: {}, options: EditImageCanvasOptions(alone: true, analyticsContext: editorAnalytics))
        }
    }

    func openTools() {
        open("media.video_tools", state: editorSize) {
            EditVideoToolsSession.preview($0, spec: spec(includeQuality: false)) { [weak self] tools, tint in
                self?.data.tools = tools
                self?.data.tint = tint
                self?.refreshPreview()
            }
        }
    }

    private func updateThumbnailsIfNeeded() {
        guard isActive, duration.isFinite, duration > 0 else { return }
        let path = data.originalUrl.path
        timeline.requestThumbnails(displaySize: displaySize, scale: System.backingScale) { size, count in
            videoFileScrubberThumbs(path: path, size: size, count: count)
            |> map { images, _ in images.map { PlatformImage($0) } }
        }
    }

    func finish() {
        guard beginClosing() else { return }
        if !data.hasChanges(duration: duration) {
            completion(data.originalUrl, nil)
            return
        }
        let spec = self.spec(includeQuality: true)
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "edited_video_\(Int64.random(in: 0 ... Int64.max)).mp4")
        let isCancelled = Atomic<Bool>(value: false)
        let keepsAudio = !spec.isMuted && mediaInfo?.hasAudio(from: spec.trimStart, to: spec.trimEnd) != false
        let info = PendingVideoRenderInfo(duration: data.trimEnd - data.trimStart, dimensions: EditVideoExport.outputDimensions(spec, display: displaySize), hasAudio: keepsAudio, source: spec.url.path, frame: {
            return EditVideoExport.frame(spec, maxSide: 800, isCancelled: { isCancelled.with { $0 } }).flatMap { Platform.current.jpegData($0, quality: 0.6) }
        })
        let useStreamingWriter = context?.appConfiguration.data?["macos_killswitch_disable_chat_streaming_video_writer"] == nil
        PendingVideoRenders.shared.add(path: url.path, info: info) { deliver in
            deferred {
                _ = info.frame
                return EditVideoExport.exportProgressively(spec, to: url, useStreamingWriter: useStreamingWriter, deliver: deliver)
            } |> runOn(Queue()) |> afterDisposed { _ = isCancelled.swap(true) }
        }
        completion(url, data)
    }

    func cancelled() {
        if beginClosing() { onCancelled?() }
    }

    private func beginClosing() -> Bool {
        guard !isClosing else { return false }
        isClosing = true
        pauseSyncingTimeline()
        return true
    }

    func makeSurface() -> EditVideoEditorSurfaceView {
        let surface = EditVideoEditorSurfaceView(frame: .zero)
        surface.playerLayer = player?.videoLayer as? LoomHostLayer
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
            guard let self = self, self.isActive else {
                return
            }
            self.data.trimStart = start
            self.data.trimEnd = end
            self.seekExact(isEnd ? end : start)
        }
        timeline.onEndTrimming = { [weak self] in
            guard let self = self, self.isActive else {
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
            guard let self = self, self.isActive else {
                return
            }
            if !self.isSeeking {
                self.isSeeking = true
                self.resumeAfterSeek = self.isPlaying
                self.pause()
            }
        }
        timeline.onSeek = { [weak self] position in
            guard let self = self, self.isActive else {
                return
            }
            self.seekExact(position)
        }
        timeline.onEndSeeking = { [weak self] in
            guard let self = self, self.isActive else {
                return
            }
            self.isSeeking = false
            if self.resumeAfterSeek {
                self.player?.play()
                self.publish()
            }
        }
    }

    private func attach(_ window: HandlerWindow?) {
        if windowAttachment.window === window { return }
        detach()
        guard let window else { return }
        windowAttachment.attach(window, modal: { [weak self] in self?.modal },
            onResize: { [weak self] in self?.updateThumbnailsIfNeeded() })
        window.set(.Space, nil, with: windowAttachment, priority: .modal) { [weak self, weak window] _ in
            if window?.hasEditableTextResponder == true { return .invokeNext }
            self?.togglePlay()
            return .invoked
        }
        updateThumbnailsIfNeeded()
        if isGif {
            play()
        }
    }

    func detach() {
        windowAttachment.detach()
        isSeeking = false
        resumeAfterSeek = false
        timeline.cancelThumbnails()
        pauseSyncingTimeline()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.videoTrim])
        trimBinding.install(on: libraries)
        screen.state["editor"] = state
        screen.libraries = libraries
        screen.media = { [weak self] element, _ in
            element.style.image == "videoEditor:player" ? self.map { LoomHostedControl($0.makeSurface()) } : nil
        }
        screen.images = trimBinding
    }

    func attach(_ screen: LoomScreenController) {
        modal = screen.hostModal
        screen.onPublish = { [weak self] value in
            switch value.asString {
            case "play": self?.togglePlay()
            case "mute": self?.toggleMute()
            case "crop": self?.openCrop()
            case "paint": self?.openPaint()
            case "tools": self?.openTools()
            default:
                if case let .record(fields) = value, let id = fields["quality"]?.asString { self?.setQuality(id) }
            }
        }
    }

    func finish(_ result: Value) {
        if result == "finish" { finish() }
        if result == "cancelled" { cancelled() }
    }

    func close() {
        detach()
        player?.clear()
    }
}

public func makeVideoEditor(context: (any AccountContextProtocol)?, url: URL, edited: EditedVideoData?, analytics: AnalyticsContext, onCancelled: @escaping () -> Void, completion: @escaping (URL, EditedVideoData?) -> Void) -> Signal<LoomScreenModal?, NoError> {
    let inspected = deferred { Signal<_, NoError>.single(Platform.current.mediaEditing?.inspect(url: edited?.originalUrl ?? url, forTrimming: true)) } |> runOn(.concurrentDefaultQueue())
    return inspected |> deliverOnMainQueue |> map { info in
        let session = EditVideoEditorSession(context: context, url: url, edited: edited, info: info, analytics: analytics, onCancelled: onCancelled, completion: completion)
        return makeMediaEditor("media.video_editor", state: editorSize(EditVideoWindowAttachment.size(for: context?.window) ?? NSMakeSize(720, 600)), host: session, analytics: analytics) as? LoomScreenModal
    }
}
