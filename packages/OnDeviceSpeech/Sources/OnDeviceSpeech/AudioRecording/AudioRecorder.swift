import Foundation

public func temporaryMediaPath(_ name: String, _ ext: String) -> String {
    return NSTemporaryDirectory() + name + "_" + UUID().uuidString + "." + ext
}


public struct RecordedAudioData {
    public let duration: Double
    public let waveform: Data?
    public let displayWaveform: AudioWaveform?
    public let id:Int64?
    public let path: String
    public init(duration: Double, waveform: Data?, displayWaveform: AudioWaveform? = nil, id: Int64?, path: String) {
        self.duration = duration
        self.waveform = waveform
        self.displayWaveform = displayWaveform
        self.id = id
        self.path = path
    }
}
