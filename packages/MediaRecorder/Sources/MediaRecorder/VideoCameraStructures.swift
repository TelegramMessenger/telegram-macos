import Foundation
import Strings
import TelegramUtils

public struct VideoRecorderPreviewCommand {
    public let trimRange: Range<Double>?
    public let seekTo: Double
    public let play: Bool
    public init(trimRange: Range<Double>?, seekTo: Double, play: Bool) {
        self.trimRange = trimRange
        self.seekTo = seekTo
        self.play = play
    }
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
        let lhs = self
        switch (lhs, rhs) {
        case (.idle, .idle), (.startingRecording, .startingRecording), (.recording, .recording), (.stoppingRecording, .stoppingRecording), (.failed, .failed):
            return true
        case let (.madeThumbnail(lhs), .madeThumbnail(rhs)):
            return lhs === rhs
        case let (.paused(lhs), .paused(rhs)):
            return lhs == rhs
        case let (.stopped(lhs), .stopped(rhs)):
            return lhs === rhs
        case let (.finishRecording(lhsPath, lhsDuration, lhsId, lhsThumb), .finishRecording(rhsPath, rhsDuration, rhsId, rhsThumb)):
            return lhsPath == rhsPath && lhsDuration == rhsDuration && lhsId == rhsId && lhsThumb === rhsThumb
        default:
            return false
        }
    }
}
