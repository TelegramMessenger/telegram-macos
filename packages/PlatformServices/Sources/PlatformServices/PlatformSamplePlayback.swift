import Foundation

public protocol PlatformSampleQueue: AnyObject {
    var isReadyForMoreMediaData: Bool { get }
    func enqueue(_ sample: AnyObject)
    func flush()
    func flushAndRemoveImage()
    func stopRequestingMediaData()
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void)
}

public protocol PlatformAudioSampleQueue: PlatformSampleQueue {
    var isMuted: Bool { get set }
    var volume: Float { get set }
}

public protocol PlatformSampleSynchronizer: AnyObject {
    var rate: Float { get }
    var currentTimeSeconds: Double { get }
    var videoQueue: any PlatformSampleQueue { get }
    var seekFrameDisplay: PlatformVideoFrameDisplay<AnyObject>? { get }
    func setRate(_ rate: Float, atSeconds seconds: Double?)
    func attachAudio(muted: Bool, volume: Float) -> (any PlatformAudioSampleQueue)?
    func detachAudio(_ audio: any PlatformAudioSampleQueue)
    func shutdown()
}

public protocol PlatformAudioSampleNormalizer: AnyObject {
    func normalize(_ sample: AnyObject) -> AnyObject
    func reset()
}

public protocol PlatformSampleBuffers: AnyObject {
    func sampleForImmediateDisplay(_ sample: AnyObject) -> AnyObject?
    func sampleMarkedDoNotDisplay(_ sample: AnyObject) -> AnyObject?
    func sampleShifted(_ sample: AnyObject, bySeconds: Double) -> AnyObject?
    func isVideoPreroll(_ sample: AnyObject, before: Double?, seekingVideo: Bool) -> Bool
    func audioSampleAfterSeek(_ sample: AnyObject, from: Double?) -> AnyObject?
    func videoPresentationDimensions(_ sample: AnyObject) -> CGSize
    func hasVideoImageBuffer(_ sample: AnyObject) -> Bool
    func makeAudioNormalizer() -> any PlatformAudioSampleNormalizer
    func sampleTimescale(_ sample: AnyObject) -> Int32?
    func enqueueSample(_ sample: AnyObject, on display: AnyObject)
}
