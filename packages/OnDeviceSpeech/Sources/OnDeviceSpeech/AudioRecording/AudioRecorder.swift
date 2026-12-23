#if os(macOS)
import Strings
import Foundation
import TelegramCore

public func temporaryMediaPath(_ name: String, _ ext: String) -> String {
    return NSTemporaryDirectory() + name + "_" + UUID().uuidString + "." + ext
}


public struct RecordedAudioData {
    public let duration: Double
    public let waveform: Data?
    public let displayWaveform: AudioWaveform?
    public let id:Int64?
    public let path: String
    public init(compressedData _: Data, duration: Double, waveform: Data?, displayWaveform: AudioWaveform? = nil, id: Int64?, path: String) {
        self.duration = duration
        self.waveform = waveform
        self.displayWaveform = displayWaveform
        self.id = id
        self.path = path
    }
}


public enum AudioRecordingState: ValueEquatable {
    case paused(duration: Double)
    case recording(duration: Double, durationMediaTimestamp: Double)
    
    public func isValueEqual(to rhs: AudioRecordingState) -> Bool {
    
        let lhs = self
        switch lhs {
        case let .paused(duration):
            if case .paused(duration) = rhs {
                return true
            } else {
                return false
            }
        case let .recording(duration, durationMediaTimestamp):
            if case .recording(duration, durationMediaTimestamp) = rhs {
                return true
            } else {
                return false
            }
        }
    }
}
#endif
