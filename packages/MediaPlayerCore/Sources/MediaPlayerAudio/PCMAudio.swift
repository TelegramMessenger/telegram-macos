import Foundation

public struct PCMAudioChunk {
    public static let sampleRate = 44100
    public static let channels = 2
    public static let bytesPerFrame = 4

    public let samples: Data
    public let sampleIndex: Int64?
    public let startSeconds: Double
    public let endSeconds: Double

    public init(samples: Data, sampleIndex: Int64?, startSeconds: Double, endSeconds: Double) {
        self.samples = samples
        self.sampleIndex = sampleIndex
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

public enum PCMAudioResult {
    case noFrames
    case skipFrame
    case frame(PCMAudioChunk)
    case finished
}
