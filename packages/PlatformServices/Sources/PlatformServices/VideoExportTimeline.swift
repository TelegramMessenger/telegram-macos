public struct VideoExportTimeline {
    public static let reorderProbeCount = 16

    public let frameTicks: Int64
    private var reorderDepth: Int?
    private var firstTime: Int64 = 0
    private var packetIndex = 0
    private var pendingTimes: [Int64] = []
    private var lastDecodeTime: Int64?

    public init(timescale: Int32, frameRate: Double) {
        let rate = frameRate.isFinite && frameRate > 0 ? frameRate : 30
        frameTicks = Int64(min(max((Double(timescale) / rate).rounded(), 1), Double(Int32.max)))
    }

    public var isResolved: Bool { reorderDepth != nil }

    public mutating func resolve(presentationTimes: [Int64], minimumDepth: Int = 0) {
        guard reorderDepth == nil else { return }
        let sorted = presentationTimes.sorted()
        reorderDepth = presentationTimes.enumerated().map { $0.offset - (sorted.firstIndex(of: $0.element) ?? 0) }.reduce(minimumDepth, max)
        firstTime = sorted.first ?? 0
    }

    public mutating func decodeTime(presentationTime: Int64) -> Int64 {
        let depth = reorderDepth ?? 0
        pendingTimes.insert(presentationTime, at: pendingTimes.firstIndex { $0 > presentationTime } ?? pendingTimes.count)
        let scheduled = packetIndex < depth ? firstTime - Int64(depth - packetIndex) * frameTicks : pendingTimes.removeFirst()
        packetIndex += 1
        var result = min(scheduled, presentationTime)
        if let lastDecodeTime, result <= lastDecodeTime { result = lastDecodeTime + 1 }
        lastDecodeTime = result
        return result
    }

    public static func reservedHeaderSize(duration: Double, frameRate: Double, audioSampleRate: Int) -> Int64 {
        let videoSamples = (duration * frameRate * 1.02).rounded(.up) + 2
        let audioSamples = (duration * Double(audioSampleRate) / 1024.0 * 1.02).rounded(.up) + 2
        let chunks = (duration / 0.5).rounded(.up) + 4
        let videoBytes = videoSamples * (5.0 + 8.0 + 8.0 + 0.5) + chunks * 2.0 * 20.0
        let audioBytes = audioSamples * 5.0 + chunks * 20.0
        return max(64 * 1024, Int64(videoBytes + audioBytes) + 64 * 1024)
    }

    public static func aacDecoderConfiguration(sampleRate: Int, channels: Int) -> [UInt8] {
        let sampleRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        let frequencyIndex = sampleRates.firstIndex(of: sampleRate) ?? 4
        let value = (2 << 11) | (frequencyIndex << 7) | (channels << 3)
        return [UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }
}

public struct VideoExportInterleaving {
    private static let window = 1.0

    public var hasAudio = false
    public var lastVideoTime = 0.0
    public var lastAudioTime = 0.0
    public var videoFinished = false
    public var audioFinished = false
    public private(set) var encodedFrames = 0
    private(set) var pendingFrames = 0
    private var pendingFrameLimit: Int

    public init(frameLimit: Int = 8) { pendingFrameLimit = frameLimit }

    public var isEncoderFull: Bool { pendingFrames >= pendingFrameLimit }
    public var acceptsVideo: Bool { !isEncoderFull && (!hasAudio || audioFinished || lastVideoTime <= lastAudioTime + VideoExportInterleaving.window) }
    public var acceptsAudio: Bool { videoFinished || lastAudioTime <= lastVideoTime + VideoExportInterleaving.window }

    public mutating func submitFrame(at time: Double) {
        lastVideoTime = time
        pendingFrames += 1
    }

    public mutating func withdrawFrame() { pendingFrames -= 1 }

    public mutating func finishFrame() {
        pendingFrames -= 1
        encodedFrames += 1
    }

    public mutating func raiseLimit(ifStalledSince encodedFrames: Int) {
        if self.encodedFrames == encodedFrames && isEncoderFull && pendingFrameLimit < 64 { pendingFrameLimit += 1 }
    }
}
