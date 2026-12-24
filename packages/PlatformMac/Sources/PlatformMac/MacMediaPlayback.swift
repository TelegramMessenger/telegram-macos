import AVFoundation
import PlatformServices

final class MacMediaPlayer: PlatformMediaPlayer {
    private let player = AVPlayer()
    private let layer: AVPlayerLayer

    init() {
        layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
    }

    var underlyingPlayer: AnyObject { player }
    var videoLayer: AnyObject { layer }
    var videoGravity: PlatformSampleGravity {
        get {
            switch layer.videoGravity {
            case .resizeAspect: return .resizeAspect
            case .resizeAspectFill: return .resizeAspectFill
            default: return .resize
            }
        }
        set {
            switch newValue {
            case .resize: layer.videoGravity = .resize
            case .resizeAspect: layer.videoGravity = .resizeAspect
            case .resizeAspectFill: layer.videoGravity = .resizeAspectFill
            }
        }
    }
    var isLoaded: Bool { player.currentItem != nil }
    var isPlaying: Bool { player.rate != 0 }
    var currentTime: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }
    var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }
    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }

    func load(_ source: PlatformMediaSource) {
        guard let resolved = macResolveMediaSource(source) else {
            clear()
            return
        }
        let item = AVPlayerItem(asset: resolved.asset)
        item.videoComposition = resolved.videoComposition
        item.audioMix = resolved.audioMix
        player.replaceCurrentItem(with: item)
    }

    func setVideoComposition(_ composition: PlatformVideoComposition?) {
        player.currentItem?.videoComposition = (composition as? MacVideoComposition)?.videoComposition
    }

    func clear() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func setForwardEndTime(_ seconds: Double?) {
        player.currentItem?.forwardPlaybackEndTime = seconds.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .invalid
    }

    func seek(to seconds: Double, tolerance: Double, completion: ((Bool) -> Void)?) {
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        let tol = tolerance <= 0 ? CMTime.zero : CMTime(seconds: tolerance, preferredTimescale: 600)
        if let completion {
            player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol, completionHandler: completion)
        } else {
            player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol)
        }
    }

    func updateAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) {
        guard let item = player.currentItem else { return }
        item.audioMix = macAudioMix(for: item.asset, muted: muted, trackVolumes: trackVolumes)
    }

    func updateVolume(_ volume: Float) {
        guard let item = player.currentItem else { return }
        let tracks = item.asset.tracks(withMediaType: .audio)
        guard !tracks.isEmpty, volume != 1 else {
            item.audioMix = nil
            return
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
        item.audioMix = mix
    }

    func observePeriodicTime(interval: Double, _ handler: @escaping (Double) -> Void) -> PlatformObservation {
        let period = CMTime(seconds: max(1.0 / 120.0, interval), preferredTimescale: 600)
        let token = player.addPeriodicTimeObserver(forInterval: period, queue: .main) { time in
            handler(time.seconds)
        }
        return PlatformBlockObservation { [weak player] in player?.removeTimeObserver(token) }
    }

    func observeDidPlayToEnd(_ handler: @escaping () -> Void) -> PlatformObservation {
        let token = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak player] notification in
            guard let item = player?.currentItem, (notification.object as AnyObject?) === item else { return }
            handler()
        }
        return PlatformBlockObservation { NotificationCenter.default.removeObserver(token) }
    }
}

final class MacLoopingVideoPlayer: PlatformLoopingVideoPlayer {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let layer: AVPlayerLayer

    init(url: URL, range: PlatformMediaRange?) {
        player.isMuted = true
        let item = AVPlayerItem(url: url)
        if let range {
            let cmRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 600), duration: CMTime(seconds: range.duration, preferredTimescale: 600))
            looper = AVPlayerLooper(player: player, templateItem: item, timeRange: cmRange)
        } else {
            looper = AVPlayerLooper(player: player, templateItem: item)
        }
        layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
    }

    var videoLayer: AnyObject { layer }
    func play() { player.play() }
    func pause() { player.pause() }

    func invalidate() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }

    deinit {
        invalidate()
    }
}
