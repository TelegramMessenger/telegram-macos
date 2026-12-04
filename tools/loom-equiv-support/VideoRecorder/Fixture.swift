import SwiftSignalKit

public struct ChatRecordingPreviewData: Equatable {
    public let path: String

    public init(path: String) {
        self.path = path
    }
}

public final class RecorderFixture {
    let statePromise = ValuePromise<VideoCameraRecordingStatus>(.idle, ignoreRepeated: true)
    let powerAndDuration = Promise<(Float, Double)>()
    let previewCommands = Promise<VideoRecorderPreviewCommand>()
    var status: VideoCameraRecordingStatus = .idle

    public init() {}

    public func publish(_ status: VideoCameraRecordingStatus) {
        statePromise.set(status)
    }

    public func publish(_ elapsed: Double) {
        powerAndDuration.set(.single((0, elapsed)))
    }

    public func publish(_ trim: VideoRecorderPreviewCommand) {
        previewCommands.set(.single(trim))
    }
}
