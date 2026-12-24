import AVFoundation
import Foundation
import PlatformServices
import QuartzCore

final class MacVideoRecorderPreview: PlatformVideoRecorderPreview {
    private struct PausedPreview {
        let path: String, layer: AVPlayerLayer, itemRange: Range<Double>?
        let endObserver: NSObjectProtocol
    }
    private let capture = AVCaptureVideoPreviewLayer()
    private var paused: PausedPreview?
    private var seekGeneration = 0

    var captureLayer: AnyObject { capture }

    init() {
        capture.videoGravity = .resizeAspectFill
        capture.opacity = 0
        capture.actions = ["opacity": NSNull()]
    }

    func installCapture(into parentLayer: AnyObject) {
        guard let parent = parentLayer as? CALayer else { return }
        parent.addSublayer(capture)
    }

    func attach(captureSession: AnyObject) {
        guard let session = captureSession as? AVCaptureSession else { return }
        capture.session = session
        if let connection = capture.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }

    func layout(frame: CGRect) {
        capture.frame = frame
        paused?.layer.frame = frame
    }

    func showLive() -> Bool {
        capture.opacity = 1
        guard let pausedLayer = removePausedPlayer() else { return false }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setCompletionBlock { [weak pausedLayer] in pausedLayer?.removeFromSuperlayer() }
        pausedLayer.actions = nil
        pausedLayer.opacity = 0
        CATransaction.commit()
        return true
    }

    func showPaused(path: String, in parentLayer: AnyObject, frame: CGRect, onEnded: @escaping () -> Void) {
        guard path != paused?.path, let parent = parentLayer as? CALayer else { return }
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
        playerLayer.frame = frame
        parent.addSublayer(playerLayer)
        let observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            onEnded()
        }
        paused = PausedPreview(path: path, layer: playerLayer, itemRange: itemRange, endObserver: observer)
        player.play()
    }

    func seekPaused(range: Range<Double>?, to seconds: Double, play: Bool) {
        guard let player = paused?.layer.player, let item = player.currentItem else { return }
        seekGeneration += 1
        let (generation, duration, itemRange) = (seekGeneration, item.duration.seconds, paused?.itemRange)
        item.forwardPlaybackEndTime = range.map { Self.clampedSeekTime($0.upperBound, duration: duration, itemRange: itemRange) } ?? .invalid
        if range == nil { player.pause() }
        guard item.status == .readyToPlay || play else { return }
        player.seek(to: Self.clampedSeekTime(seconds, duration: duration, itemRange: itemRange), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            DispatchQueue.main.async { if finished, play, self?.seekGeneration == generation { player?.play() } }
        }
    }

    func showFinished() {
        removePausedPlayer()?.removeFromSuperlayer()
        capture.removeFromSuperlayer()
    }

    func hideCapture() {
        capture.opacity = 0
    }

    private static func clampedSeekTime(_ seconds: Double, duration: Double, itemRange: Range<Double>?) -> CMTime {
        CMTime(seconds: PlatformVideoRecorderSeek.clampedSeekSeconds(seconds, duration: duration, itemRange: itemRange), preferredTimescale: 1000)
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
