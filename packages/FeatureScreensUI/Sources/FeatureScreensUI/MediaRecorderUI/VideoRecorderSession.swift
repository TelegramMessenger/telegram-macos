import AppAnalytics; import AVFoundation; import ChatModeTypes; import Foundation
import InputDataUI; import LoomCore; import FoundationUtils; import PlatformServices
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
            if let session = state.pipeline.session as? AVCaptureSession {
                preview.attach(session)
            }
            guard !isCapturing else { return }
            isCapturing = true
            state.start()
        case .videoRecorderShowLive:
            state.analyticsRecordingJourney?.started()
            state.analyticsRecordingJourney?.resumed()
            preview.showLive()
        case .videoRecorderShowPaused:
            guard case let .paused(info) = status else { return }
            state.analyticsRecordingJourney?.paused()
            preview.showPaused(info.path)
        case .videoRecorderShowFinished:
            guard case let .finishRecording(path, _, _, thumb) = status else { return }
            preview.showFinished(path, thumbnail: thumb)
        case .videoRecorderSaveThumbnail:
            guard case let .madeThumbnail(thumbnail) = status else { return }
            if let cg: LoomPixelImage = Platform.current.nativeImage(thumbnail) {
                _ = cg.blurred.saveToFile(NSTemporaryDirectory() + "video_last_thumbnail.jpg")
            }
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
        state.pipeline.stopCapture(keepingAlive: preview.capture)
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
        let path: String, layer: AVPlayerLayer, itemRange: Range<Double>?
        var trimRange: Range<Double>?
        let endObserver: NSObjectProtocol
    }
    let capture = AVCaptureVideoPreviewLayer()
    private let placeholder = SimpleLayer()
    let finishedPlayer = GIFPlayer()
    private var paused: PausedPreview?
    private var seekGeneration = 0
    var nativeHost: LoomHost { finishedPlayer.slot.view }
    init() {
        finishedPlayer.sampleBufferLayer.isHidden = true
        capture.videoGravity = .resizeAspectFill
        capture.opacity = 0
        capture.actions = ["opacity": NSNull()]
        finishedPlayer.layer.addSublayer(placeholder)
        finishedPlayer.layer.addSublayer(capture)
    }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
        capture.frame = CGRect(origin: .zero, size: element.frame.size)
        placeholder.frame = NSRect(x: capture.frame.midX - 150, y: capture.frame.midY - 150, width: 300, height: 300)
        paused?.layer.frame = capture.frame
    }
    func attach(_ session: AVCaptureSession) {
        capture.session = session
        if let connection = capture.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }
    func showLive() {
        hideFinished()
        capture.opacity = 1
        let fade = ContainedViewLayoutTransition.animated(duration: 0.3, curve: .easeInEaseOut)
        if let pausedLayer = removePausedPlayer() {
            fade.updateAlpha(layer: pausedLayer, alpha: 0, completion: { [weak pausedLayer] _ in pausedLayer?.removeFromSuperlayer() })
        } else {
            fade.updateAlpha(layer: placeholder, alpha: 0)
        }
    }
    func showPaused(_ path: String) {
        hideFinished()
        (placeholder.opacity, capture.opacity) = (0, 0)
        guard path != paused?.path else { return }
        removePausedPlayer()?.removeFromSuperlayer()
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let itemRange = (asset.tracks(withMediaType: .video).first?.timeRange).flatMap { times in
            times.start.seconds.isFinite && times.end.seconds.isFinite && times.end.seconds > times.start.seconds ? times.start.seconds ..< times.end.seconds : nil
        }
        let item = AVPlayerItem(asset: asset), player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
        playerLayer.frame = finishedPlayer.layer.bounds
        finishedPlayer.layer.addSublayer(playerLayer)
        let observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.seekPreview(range: self.paused?.trimRange, to: self.paused?.trimRange?.lowerBound ?? 0, play: true)
        }
        paused = PausedPreview(path: path, layer: playerLayer, itemRange: itemRange, trimRange: nil, endObserver: observer)
        player.play()
    }
    func showFinished(_ path: String, thumbnail: PlatformImage?) {
        removePausedPlayer()?.removeFromSuperlayer()
        capture.removeFromSuperlayer()
        finishedPlayer.set(data: AVGifData.dataFrom(path))
        finishedPlayer.sampleBufferLayer.isHidden = false
        placeholder.contents = thumbnail.flatMap { Platform.current.nativeImage($0) }
        ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInEaseOut).updateAlpha(layer: placeholder, alpha: 0)
    }
    func seekPreview(range: Range<Double>?, to seconds: Double, play: Bool) {
        guard let player = paused?.layer.player, let item = player.currentItem else { return }
        paused?.trimRange = range
        seekGeneration += 1
        let (generation, duration, itemRange) = (seekGeneration, item.duration.seconds, paused?.itemRange)
        item.forwardPlaybackEndTime = range.map { Self.clampedSeekTime($0.upperBound, duration: duration, itemRange: itemRange) } ?? .invalid
        if range == nil { player.pause() }
        guard item.status == .readyToPlay || play else { return }
        player.seek(to: Self.clampedSeekTime(seconds, duration: duration, itemRange: itemRange), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            DispatchQueue.main.async { if finished, play, self?.seekGeneration == generation { player?.play() } }
        }
    }
    static func clampedSeekTime(_ seconds: Double, duration: Double, itemRange: Range<Double>?) -> CMTime {
        var position = duration.isFinite && duration > 0 ? min(seconds, duration - 0.05) : seconds
        if let itemRange { position = max(itemRange.lowerBound, min(position, itemRange.upperBound - 0.05)) }
        return CMTime(seconds: max(0, position), preferredTimescale: 1000)
    }
    private func hideFinished() {
        finishedPlayer.set(data: nil)
        finishedPlayer.sampleBufferLayer.isHidden = true
    }
    private func removePausedPlayer() -> AVPlayerLayer? {
        seekGeneration += 1
        guard let paused = self.paused else { return nil }
        self.paused = nil
        NotificationCenter.default.removeObserver(paused.endObserver)
        paused.layer.player?.pause()
        return paused.layer
    }
    deinit { removePausedPlayer()?.removeFromSuperlayer() }
}
