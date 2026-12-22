import Foundation; import LoomCore
import SwiftSignalKit
import TelegramMediaImages

public func prepareAvatarVideoImages(_ signal: Signal<VideoAvatarGeneratorState, NoError>, includeCompleted: Bool = false) -> Signal<(VideoAvatarGeneratorState, LoomPixelImage?), NoError> {
    return signal |> mapToQueue { state -> Signal<(VideoAvatarGeneratorState, LoomPixelImage?), NoError> in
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
