import Foundation
import Strings
import TelegramUtils

public struct VideoRecorderPreviewCommand {
    public let trimRange: Range<Double>?
    public let seekTo: Double
    public let play: Bool
    public init(trimRange: Range<Double>?, seekTo: Double, play: Bool) { (self.trimRange, self.seekTo, self.play) = (trimRange, seekTo, play) }
}

public enum VideoRecordingStatus<Thumbnail: AnyObject>: ValueEquatable {
    case idle
    case startingRecording
    case recording
    case madeThumbnail(Thumbnail)
    case stoppingRecording
    case paused(info: ChatRecordingPreviewData)
    case stopped(thumb: Thumbnail?)
    case failed
    case finishRecording(path:String, duration:Int, id: Int64?, thumb: Thumbnail?)

    public func isValueEqual(to rhs: VideoRecordingStatus) -> Bool {
        switch (self, rhs) {
        case (.idle, .idle), (.startingRecording, .startingRecording), (.recording, .recording), (.stoppingRecording, .stoppingRecording), (.failed, .failed): true
        case let (.madeThumbnail(lhs), .madeThumbnail(rhs)): lhs === rhs
        case let (.paused(lhs), .paused(rhs)): lhs == rhs
        case let (.stopped(lhs), .stopped(rhs)): lhs === rhs
        case let (.finishRecording(lhsPath, lhsDuration, lhsId, lhsThumb), .finishRecording(rhsPath, rhsDuration, rhsId, rhsThumb)):
            lhsPath == rhsPath && lhsDuration == rhsDuration && lhsId == rhsId && lhsThumb === rhsThumb
        default: false
        }
    }
}
