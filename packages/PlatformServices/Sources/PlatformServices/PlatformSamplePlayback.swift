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

public protocol PlatformSamplePlayback: AnyObject {
    var sampleBuffers: any PlatformSampleBuffers { get }
    func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)?
}

public extension Platform {
    static var samplePlayback: PlatformSamplePlayback?
}

public enum PlatformSampleRules {
    public static func isPreroll(start: Double, before: Double, seekingVideo: Bool, isPicture: () -> Bool, end: () -> Double) -> Bool {
        guard start < before else { return false }
        guard seekingVideo, isPicture() else { return true }
        let end = end()
        return !end.isFinite || end <= before
    }

    public static func audioAfterSeek<Sample>(_ sample: Sample, from: Double, start: Double, end: () -> Double, count: () -> Int,
                                              time: (Int) -> Double?, tail: (_ first: Int, _ count: Int) -> Sample?) -> Sample? {
        guard start < from else { return sample }
        let end = end()
        guard end.isFinite, end > from else { return nil }
        let count = count()
        var lower = 1
        var upper = count
        while lower < upper {
            let index = lower + (upper - lower) / 2
            guard let seconds = time(index) else { return nil }
            if seconds < from {
                lower = index + 1
            } else {
                upper = index
            }
        }
        guard lower < count else { return nil }
        return tail(lower, count - lower)
    }
}

public struct PlatformAudioContinuity<Time> {
    private var run: (sampleRate: Int32, anchor: Time, samples: Int64)?

    public init() {}

    public mutating func reset() {
        run = nil
    }

    public mutating func add(_ samples: Int64, sampleRate: Int32, at time: Time, expected: (Time, Int64, Int32) -> Time,
                             seconds: (_ from: Time, _ to: Time) -> Double, move: (Time) -> Bool) {
        let restarted = (sampleRate: sampleRate, anchor: time, samples: samples)
        guard var current = run, current.sampleRate == sampleRate else {
            run = restarted
            return
        }
        let due = expected(current.anchor, current.samples, sampleRate)
        let delta = seconds(due, time)
        guard delta.isFinite, abs(delta) <= 2.0 / 1000.0, move(due) else {
            run = restarted
            return
        }
        let (total, overflow) = current.samples.addingReportingOverflow(samples)
        current.samples = total
        run = overflow ? restarted : current
    }
}
