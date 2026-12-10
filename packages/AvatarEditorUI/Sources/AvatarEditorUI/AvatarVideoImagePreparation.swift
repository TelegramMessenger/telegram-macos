import AppKit
import SwiftSignalKit
import TelegramMediaImages

public func prepareAvatarVideoImages(_ signal: Signal<VideoAvatarGeneratorState, NoError>, includeCompleted: Bool = false) -> Signal<(VideoAvatarGeneratorState, NSImage?), NoError> {
    return signal |> mapToQueue { state -> Signal<(VideoAvatarGeneratorState, NSImage?), NoError> in
        let path: String?
        switch state {
        case let .start(value):
            path = value
        case let .complete(thumb, _, _) where includeCompleted:
            path = thumb
        default:
            path = nil
        }
        if let path {
            return isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (state, $0) }
        }
        return .single((state, nil))
    }
}
