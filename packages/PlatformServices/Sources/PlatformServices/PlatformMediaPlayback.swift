import Foundation

public protocol PlatformMediaPlayer: AnyObject {
    var underlyingPlayer: AnyObject { get }
    var videoLayer: AnyObject { get }
    var videoGravity: PlatformSampleGravity { get set }
    var isLoaded: Bool { get }
    var isPlaying: Bool { get }
    var currentTime: Double { get }
    var isMuted: Bool { get set }
    var volume: Float { get set }
    func load(_ source: PlatformMediaSource)
    func setVideoComposition(_ composition: PlatformVideoComposition?)
    func clear()
    func play()
    func pause()
    func setForwardEndTime(_ seconds: Double?)
    func seek(to seconds: Double, tolerance: Double, completion: ((Bool) -> Void)?)
    func updateAudioVolumes(muted: Bool, trackVolumes: [Int32: Float])
    func updateVolume(_ volume: Float)
    func observePeriodicTime(interval: Double, _ handler: @escaping (Double) -> Void) -> PlatformObservation
    func observeDidPlayToEnd(_ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformMediaPlayer {
    var videoGravity: PlatformSampleGravity {
        get { .resizeAspectFill }
        set {}
    }

    func setVideoComposition(_ composition: PlatformVideoComposition?) {}
}

public protocol PlatformLoopingVideoPlayer: AnyObject {
    var videoLayer: AnyObject { get }
    func play()
    func pause()
    func invalidate()
}
