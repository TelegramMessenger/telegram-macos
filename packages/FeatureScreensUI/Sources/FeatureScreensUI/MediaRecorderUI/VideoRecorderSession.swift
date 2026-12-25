import AppAnalytics; import ChatModeTypes; import Foundation
import InputDataUI; import LoomCore; import PlatformServices; import FoundationUtils; import LoomSignalBridge
import LoomTelegramAPI; import LoomUI; import MediaRecorder; import SwiftSignalKit; import TelegramMedia
import TelegramMediaImages

final class VideoRecorderSession: LoomAppDataHost, LoomBoundLibrary {
    let preview = VideoRecorderLoomPreview()
    private let state: ChatRecordingVideoState, sendMedia: ([MediaSenderContainer]) -> Void
    private let sendRecordedMedia: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?
    private var status: VideoCameraRecordingStatus = .idle, isCapturing = false
    static func mediaFactory(preview: VideoRecorderLoomPreview) -> LoomNativeControlFactory {
        { [preview] element, _ in element.style.image == "videoRecorder:preview" ? preview : nil }
    }
    init(state: ChatRecordingVideoState, sendMedia: @escaping ([MediaSenderContainer]) -> Void, sendRecordedMedia: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?) {
        (self.state, self.sendMedia, self.sendRecordedMedia) = (state, sendMedia, sendRecordedMedia)
    }
    convenience init?(_ arguments: LoomScreenArguments) {
        guard let state: ChatRecordingVideoState = arguments.native("recording"), let send: ([MediaSenderContainer]) -> Void = arguments.native("send") else { return nil }
        self.init(state: state, sendMedia: send, sendRecordedMedia: arguments.native("sendRecorded"))
    }
    deinit { stopCapture() }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(["limit": .double(VideoRecorderPipeline.videoMessageMaxDuration), "shape": .int(Int(state.shape.rawValue))]) { $1 }
        screen.media = Self.mediaFactory(preview: preview)
    }
    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("video.recorder") { self }
        guard let modal = screen.hostModal else { return }
        modal.analyticsContext = state.analyticsContext ?? Analytics.shared.unresolvedContext()
        modal.handleAllEvents = false
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case .videoRecorderStatus:
            var revision = 0
            return (state.pipeline.statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] status in
                self?.status = status
                revision += 1
                update(.record(["kind": .string(Self.statusCase(of: status)), "revision": .int(revision)]))
            }).dispose
        case .videoRecorderDuration(let active):
            guard active else { return {} }
            return (state.pipeline.powerAndDuration.get() |> deliverOnMainQueue).start(next: { _, duration in update(.double(duration)) }).dispose
        case .videoRecorderPreviewCommands:
            var revision = 0
            return (state.previewCommands.get() |> deliverOnMainQueue).start(next: { command in
                revision += 1
                let trimRange = command.trimRange.map { Value.record(["lowerBound": .double($0.lowerBound), "upperBound": .double($0.upperBound)]) }
                update(.record(["trimRange": trimRange ?? .null, "seekTo": .double(command.seekTo), "play": .bool(command.play), "revision": .int(revision)]))
            }).dispose
        default: return {}
        }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .videoRecorderShapeCircle: state.shape = .circle
        case .videoRecorderShapeHeart: state.shape = .heart
        case .videoRecorderShapeHexagon: state.shape = .hexagon
        case .videoRecorderShapeSquircle: state.shape = .squircle
        case .videoRecorderStart:
            preview.attach(state.pipeline.preview)
            guard !isCapturing else { return }
            isCapturing = true
            state.start()
        case .videoRecorderShowLive:
            state.analyticsRecordingJourney?.started()
            state.analyticsRecordingJourney?.resumed()
            preview.showLive(in: call.origin as? LoomView)
        case .videoRecorderShowPaused:
            guard case let .paused(info) = status else { return }
            state.analyticsRecordingJourney?.paused()
            preview.showPaused(info.path, duration: info.duration)
        case .videoRecorderShowFinished:
            guard case let .finishRecording(path, _, _, _) = status else { return }
            preview.showFinished(path)
        case .videoRecorderSaveThumbnail:
            guard case let .madeThumbnail(thumbnail) = status else { return }
            _ = thumbnail.blurred.saveToFile(NSTemporaryDirectory() + "video_last_thumbnail.jpg")
        case .videoRecorderStopCapture: stopCapture()
        case .videoRecorderFail: if !state.claimedDurationLimitData { state.analyticsRecordingJourney?.fail(.preparation) }
        case .videoRecorderCancel: state.cancel()
        case .videoRecorderSeekPreview(let range, let seek, let play):
            preview.seekPreview(range: Self.parseTrimRange(range), to: seek, play: play)
        case .videoRecorderSubmitAtLimit(let event): call.send(event, [.bool(submitAtLimit())])
        default: break
        }
    }
    private func stopCapture() {
        guard isCapturing else { return }
        isCapturing = false
        state.pipeline.stopCapture()
    }

    private func submitAtLimit() -> Bool {
        guard !state.didRequestStop, let recordedData = state.claimDurationLimitData() else { return false }
        let pipeline = state.pipeline, journey = state.analyticsRecordingJourney
        let request = journey?.prepareSubmission(via: .durationLimit)
        let data = request?.observingPreparation(recordedData) ?? recordedData
        state.stop()
        _ = (pipeline.statePromise.get() |> filter {
            switch $0 { case .finishRecording, .stopped, .failed: true; default: false }
        } |> take(1) |> deliverOnMainQueue).start(next: { if case .failed = $0 { journey?.fail(.preparation) } })
        _ = data.start(next: { [sendMedia, sendRecordedMedia] media in
            if let sendRecordedMedia { sendRecordedMedia(media, request) } else { request?.end(); sendMedia(media) }
        }, completed: { withExtendedLifetime(pipeline) {} })
        return true
    }
    static func parseTrimRange(_ value: Value) -> Range<Double>? {
        guard case let .list(bounds) = value, bounds.count == 2, let lower = bounds[0].asDouble, lower.isFinite,
              let upper = bounds[1].asDouble, upper.isFinite, upper >= lower else { return nil }
        return lower ..< upper
    }
    static func statusCase(of status: VideoCameraRecordingStatus) -> String {
        switch status {
        case .idle: "idle"
        case .startingRecording: "startingRecording"
        case .recording: "recording"
        case .paused: "paused"
        case .madeThumbnail: "madeThumbnail"
        case .stoppingRecording: "stoppingRecording"
        case .finishRecording: "finishRecording"
        case .stopped: "stopped"
        case .failed: "failed"
        }
    }
}

final class VideoRecorderLoomPreview: LoomNativeSlot, LoomHostProvider {
    private struct PausedPreview {
        let path: String, player: PlatformMediaPlayer, layer: LoomHostLayer, surface: SimpleLayer, duration: Double
        var trimRange: Range<Double>?
        let end: PlatformObservation
    }
    private(set) var capture: LoomHostLayer?
    private let live = SimpleLayer()
    let finishedPlayer = GIFPlayer()
    private var paused: PausedPreview?
    private var seekGeneration = 0
    private var size = CGSize.zero
    var nativeHost: LoomHost { finishedPlayer.slot.view }
    init() {
        finishedPlayer.sampleBufferLayer.isHidden = true
        live.opacity = 0
        finishedPlayer.layer.addSublayer(live)
    }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
        size = element.frame.size
        capture?.frame = CGRect(origin: .zero, size: size)
        paused?.surface.frame = CGRect(origin: .zero, size: size)
        paused?.layer.frame = CGRect(origin: .zero, size: size)
    }
    func attach(_ layer: AnyObject?) {
        guard capture == nil, let layer = layer as? LoomHostLayer else { return }
        layer.frame = CGRect(origin: .zero, size: size)
        LayerMount(layer: layer, frame: layer.frame).place(in: live)
        capture = layer
    }
    func showLive(in screen: LoomView?) {
        hideFinished()
        live.opacity = 1
        guard let layer = removePausedPlayer() else { return }
        let remove: () -> Void = { [weak layer] in layer?.removeFromSuperlayer() }
        if screen?.mirrorKeyframes(of: "resume-fade", onto: layer, holdsLastFrame: true, completesWhenCut: true, completion: remove) != true { remove() }
    }
    func showPaused(_ path: String, duration: Double) {
        hideFinished()
        live.opacity = 0
        guard path != paused?.path else { return }
        removePausedPlayer()?.removeFromSuperlayer()
        guard let player = Platform.current.makeMediaPlayer(), let layer = player.videoLayer as? LoomHostLayer else { return }
        player.load(.url(URL(fileURLWithPath: path)))
        let surface = SimpleLayer(frame: finishedPlayer.layer.bounds)
        surface.backgroundColor = PlatformColor.black.cgColor
        layer.frame = surface.bounds
        LayerMount(layer: layer, frame: layer.frame).place(in: surface)
        finishedPlayer.layer.addSublayer(surface)
        let end = player.observeDidPlayToEnd { [weak self] in
            guard let self else { return }
            self.seekPreview(range: self.paused?.trimRange, to: self.paused?.trimRange?.lowerBound ?? 0, play: true)
        }
        paused = PausedPreview(path: path, player: player, layer: layer, surface: surface, duration: duration, trimRange: nil, end: end)
        player.play()
    }
    func showFinished(_ path: String) {
        removePausedPlayer()?.removeFromSuperlayer()
        capture?.removeFromSuperlayer()
        finishedPlayer.set(data: AVGifData.dataFrom(path))
        finishedPlayer.sampleBufferLayer.isHidden = false
    }
    func seekPreview(range: Range<Double>?, to seconds: Double, play: Bool) {
        guard let player = paused?.player, let duration = paused?.duration else { return }
        paused?.trimRange = range
        seekGeneration += 1
        let generation = seekGeneration
        player.setForwardEndTime(range.map { Self.clampedSeekTime($0.upperBound, duration: duration) })
        if range == nil { player.pause() }
        player.seek(to: Self.clampedSeekTime(seconds, duration: duration), tolerance: 0) { [weak self, weak player] finished in
            DispatchQueue.main.async { if finished, play, self?.seekGeneration == generation { player?.play() } }
        }
    }
    static func clampedSeekTime(_ seconds: Double, duration: Double) -> Double {
        max(0, duration.isFinite && duration > 0 ? min(seconds, duration - 0.05) : seconds)
    }
    private func hideFinished() {
        finishedPlayer.set(data: nil)
        finishedPlayer.sampleBufferLayer.isHidden = true
    }
    private func removePausedPlayer() -> SimpleLayer? {
        seekGeneration += 1
        guard let paused else { return nil }
        self.paused = nil
        paused.end.cancel()
        paused.player.pause()
        return paused.surface
    }
    deinit { removePausedPlayer()?.removeFromSuperlayer() }
}
