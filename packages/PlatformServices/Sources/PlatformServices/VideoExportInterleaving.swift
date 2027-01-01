public struct VideoExportInterleaving {
    private static let window = 1.0

    public var hasAudio = false
    public var lastVideoTime = 0.0
    public var lastAudioTime = 0.0
    public var videoFinished = false
    public var audioFinished = false
    public private(set) var encodedFrames = 0
    private var pendingFrames = 0
    private var pendingFrameLimit: Int

    public init(frameLimit: Int = 8) { pendingFrameLimit = frameLimit }

    public var isEncoderFull: Bool { pendingFrames >= pendingFrameLimit }
    public var acceptsVideo: Bool { !isEncoderFull && (!hasAudio || audioFinished || lastVideoTime <= lastAudioTime + VideoExportInterleaving.window) }
    public var acceptsAudio: Bool { videoFinished || lastAudioTime <= lastVideoTime + VideoExportInterleaving.window }

    public mutating func submitFrame(at time: Double) {
        lastVideoTime = time
        pendingFrames += 1
    }

    public mutating func finishFrame() {
        pendingFrames -= 1
        encodedFrames += 1
    }

    public mutating func raiseLimit(ifStalledSince encodedFrames: Int) {
        if self.encodedFrames == encodedFrames && isEncoderFull && pendingFrameLimit < 64 { pendingFrameLimit += 1 }
    }
}
