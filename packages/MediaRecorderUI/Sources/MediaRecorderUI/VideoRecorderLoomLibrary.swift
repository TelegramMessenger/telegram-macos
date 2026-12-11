import AppKit
import AVFoundation
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit
import GIFPlayer
import MediaSenderTypes
import TelegramTheme
import MediaRecorder

enum VideoRecorderLoomLibrary {
    struct Context {
        let state: ChatRecordingVideoState
        let sendMedia: ([MediaSenderContainer]) -> Void
        let sendRecordedMedia: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?
    }

    struct Screen {
        let libraries: LoomLibraries
        let images: LoomImageSource
        let preview: VideoRecorderLoomPreview

        var media: LoomNativeControlFactory {
            { [preview] element, _ in
                element.style.image == "videoRecorder:preview" ? preview : nil
            }
        }

        init(libraries: LoomLibraries, preview: VideoRecorderLoomPreview) {
            self.libraries = libraries
            self.preview = preview
            let images = LoomImagePipeline()
            images.register("videoRecorder:shadow") { _, _, _, deliver in
                deliver(TelegramThemeHooks.shared.image(.iconVideoMessageShadow).precomposed(), true)
                return nil
            }
            self.images = images
        }
    }

    static func make(context: Context) -> Screen {
        let libraries = LoomLibraries([LoomTelegramLibraries.videoRecorder])
        let preview = VideoRecorderLoomPreview()
        let capture = Capture(context: context)
        let state = context.state
        let pipeline = state.pipeline

        libraries.implementSource("videoRecorder.status") { _, _, update in
            var revision = 0
            let disposable = (pipeline.statePromise.get() |> deliverOnMainQueue).start(next: { status in
                capture.status = status
                revision += 1
                update(.record(["kind": .string(statusCase(of: status)), "revision": .int(revision)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("videoRecorder.duration") { args, _, update in
            guard args[0].isTruthy else { return {} }
            let disposable = (pipeline.powerAndDuration.get() |> deliverOnMainQueue).start(next: { _, duration in
                update(.double(duration))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("videoRecorder.previewCommands") { _, _, update in
            var revision = 0
            let disposable = (state.previewCommands.get() |> deliverOnMainQueue).start(next: { command in
                revision += 1
                let trimRange = command.trimRange.map {
                    Value.record(["lowerBound": .double($0.lowerBound), "upperBound": .double($0.upperBound)])
                }
                update(.record([
                    "trimRange": trimRange ?? .null,
                    "seekTo": .double(command.seekTo),
                    "play": .bool(command.play),
                    "revision": .int(revision)
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("videoRecorder.start") { _, _ in
            preview.attach(pipeline.session)
            capture.start()
        }
        libraries.implementAction("videoRecorder.showLive") { _, _ in
            state.analyticsRecordingJourney?.started()
            state.analyticsRecordingJourney?.resumed()
            preview.showLive()
        }
        libraries.implementAction("videoRecorder.showPaused") { _, _ in
            guard case let .paused(info) = capture.status else { return }
            state.analyticsRecordingJourney?.paused()
            preview.showPaused(info.path)
        }
        libraries.implementAction("videoRecorder.showFinished") { _, _ in
            guard case let .finishRecording(path, _, _, thumb) = capture.status else { return }
            preview.showFinished(path, thumbnail: thumb)
        }
        libraries.implementAction("videoRecorder.seekPreview") { args, _ in
            guard let seek = args[1].asDouble, seek.isFinite else { return }
            var range: Range<Double>?
            if case let .list(bounds) = args[0], bounds.count == 2,
               let lower = bounds[0].asDouble, lower.isFinite,
               let upper = bounds[1].asDouble, upper.isFinite, upper >= lower {
                range = lower ..< upper
            }
            preview.seekPreview(range: range, to: seek, play: args[2].isTruthy)
        }
        libraries.implementAction("videoRecorder.saveThumbnail") { _, _ in
            guard case let .madeThumbnail(thumbnail) = capture.status else { return }
            _ = MediaRecorderHooks.shared.saveBlurredThumbnail?(thumbnail, NSTemporaryDirectory() + "video_last_thumbnail.jpg")
        }
        libraries.implementAction("videoRecorder.stopCapture") { _, _ in
            capture.stopCapture()
        }
        libraries.implementAction("videoRecorder.fail") { _, _ in
            capture.failPreparation()
        }
        libraries.implementAction("videoRecorder.cancel") { _, _ in
            state.cancel()
        }
        libraries.implementAction("videoRecorder.submitAtLimit") { args, call in
            call.send(args[0].text, [.bool(capture.submitAtLimit())])
        }
        return Screen(libraries: libraries, preview: preview)
    }

    private static func statusCase(of status: VideoCameraRecordingStatus) -> String {
        switch status {
        case .idle: return "idle"
        case .startingRecording: return "startingRecording"
        case .recording: return "recording"
        case .paused: return "paused"
        case .madeThumbnail: return "madeThumbnail"
        case .stoppingRecording: return "stoppingRecording"
        case .finishRecording: return "finishRecording"
        case .stopped: return "stopped"
        case .failed: return "failed"
        }
    }

    private final class Capture {
        let context: Context
        var status: VideoCameraRecordingStatus = .idle
        private var isCapturing = false

        init(context: Context) {
            self.context = context
        }

        func start() {
            guard !isCapturing else { return }
            isCapturing = true
            context.state.start()
        }

        func stopCapture() {
            guard isCapturing else { return }
            isCapturing = false
            context.state.pipeline.stopCapture()
        }

        func failPreparation() {
            if !context.state.claimedDurationLimitData {
                context.state.analyticsRecordingJourney?.fail(.preparation)
            }
        }

        func submitAtLimit() -> Bool {
            let state = context.state
            guard !state.didRequestStop, let recordedData = state.claimDurationLimitData() else { return false }
            let pipeline = state.pipeline
            let journey = state.analyticsRecordingJourney
            let request = journey?.prepareSubmission(via: .durationLimit)
            let data = request?.observingPreparation(recordedData) ?? recordedData
            let sendRecordedMedia = context.sendRecordedMedia
            let sendMedia = context.sendMedia
            state.stop()
            let finalStatus = pipeline.statePromise.get() |> filter { status in
                switch status {
                case .finishRecording, .stopped, .failed: return true
                default: return false
                }
            } |> take(1) |> deliverOnMainQueue
            _ = finalStatus.start(next: { status in
                if case .failed = status {
                    journey?.fail(.preparation)
                }
            })
            _ = data.start(next: { media in
                if let sendRecordedMedia {
                    sendRecordedMedia(media, request)
                } else {
                    request?.end()
                    sendMedia(media)
                }
            }, completed: {
                withExtendedLifetime(pipeline) {}
            })
            return true
        }

        deinit {
            stopCapture()
        }
    }
}

final class VideoRecorderLoomPreview: NSView, LoomNativeControl {
    private let capture = AVCaptureVideoPreviewLayer()
    private let placeholder = CALayer()
    private let finishedPlayer = GIFPlayerView()
    private var pausedLayer: AVPlayerLayer?
    private var pausedItemRange: Range<Double>?
    private var pausedTrimRange: Range<Double>?
    private var pausedPath: String?
    private var pausedEndObserver: NSObjectProtocol?
    private var seekGeneration = 0

    var view: NSView { self }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
        finishedPlayer.isHidden = true
        finishedPlayer.autoresizingMask = [.width, .height]
        addSubview(finishedPlayer)
        placeholder.contents = TelegramThemeHooks.shared.image(.videoMessagePlaceholder).precomposed()
        placeholder.actions = ["opacity": NSNull()]
        layer?.addSublayer(placeholder)
        capture.videoGravity = .resizeAspectFill
        capture.opacity = 0
        capture.actions = ["opacity": NSNull()]
        layer?.addSublayer(capture)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layer?.cornerRadius = bounds.width / 2
        capture.frame = bounds
        placeholder.frame = NSRect(x: bounds.midX - 150, y: bounds.midY - 150, width: 300, height: 300)
        pausedLayer?.frame = bounds
    }

    func attach(_ session: AVCaptureSession) {
        capture.session = session
        if let connection = capture.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }

    func showLive() {
        finishedPlayer.set(data: nil)
        finishedPlayer.isHidden = true
        capture.opacity = 1
        if let layer = removePausedPlayer() {
            layer.opacity = 0
            layer.animateAlpha(from: 1, to: 0, duration: 0.3, completion: { [weak layer] _ in
                layer?.removeFromSuperlayer()
            })
        } else {
            placeholder.opacity = 0
            placeholder.animateAlpha(from: 1, to: 0, duration: 0.3)
        }
    }

    func showPaused(_ path: String) {
        finishedPlayer.set(data: nil)
        finishedPlayer.isHidden = true
        placeholder.opacity = 0
        capture.opacity = 0
        guard path != pausedPath else { return }

        removePausedPlayer()?.removeFromSuperlayer()
        pausedPath = path
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        if let times = asset.tracks(withMediaType: .video).first?.timeRange,
           times.start.seconds.isFinite, times.end.seconds.isFinite,
           times.end.seconds > times.start.seconds {
            pausedItemRange = times.start.seconds ..< times.end.seconds
        }
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause

        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.frame = bounds
        layer?.addSublayer(playerLayer)
        pausedLayer = playerLayer
        pausedEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.seekPreview(range: self.pausedTrimRange, to: self.pausedTrimRange?.lowerBound ?? 0, play: true)
        }
        player.play()
    }

    func showFinished(_ path: String, thumbnail: CGImage?) {
        removePausedPlayer()?.removeFromSuperlayer()
        capture.removeFromSuperlayer()
        finishedPlayer.set(data: AVGifData.dataFrom(path))
        finishedPlayer.isHidden = false
        placeholder.contents = thumbnail
        placeholder.opacity = 0
        placeholder.animateAlpha(from: 1, to: 0, duration: 0.2)
    }

    func seekPreview(range: Range<Double>?, to seconds: Double, play: Bool) {
        guard let player = pausedLayer?.player, let item = player.currentItem else { return }
        pausedTrimRange = range
        seekGeneration += 1
        let generation = seekGeneration
        if let range {
            item.forwardPlaybackEndTime = time(range.upperBound, duration: item.duration.seconds)
        } else {
            item.forwardPlaybackEndTime = .invalid
            player.pause()
        }
        guard item.status == .readyToPlay || play else { return }
        player.seek(to: time(seconds, duration: item.duration.seconds), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            DispatchQueue.main.async {
                guard finished, play, self?.seekGeneration == generation else { return }
                player?.play()
            }
        }
    }

    private func time(_ seconds: Double, duration: Double) -> CMTime {
        var position = seconds
        if duration.isFinite, duration > 0 {
            position = min(position, duration - 0.05)
        }
        if let range = pausedItemRange {
            position = max(range.lowerBound, min(position, range.upperBound - 0.05))
        }
        return CMTime(seconds: max(0, position), preferredTimescale: 1000)
    }

    private func removePausedPlayer() -> AVPlayerLayer? {
        seekGeneration += 1
        if let pausedEndObserver {
            NotificationCenter.default.removeObserver(pausedEndObserver)
        }
        let layer = pausedLayer
        layer?.player?.pause()
        pausedLayer = nil
        pausedEndObserver = nil
        pausedPath = nil
        pausedTrimRange = nil
        pausedItemRange = nil
        return layer
    }

    deinit {
        removePausedPlayer()?.removeFromSuperlayer()
    }
}
