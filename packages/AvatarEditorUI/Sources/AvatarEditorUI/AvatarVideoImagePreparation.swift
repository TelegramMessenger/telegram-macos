import Foundation; import LoomCore
import SwiftSignalKit
import TelegramMediaImages

public func prepareAvatarVideoImages(_ signal: Signal<VideoAvatarGeneratorState, NoError>, includeCompleted: Bool = false) -> Signal<(VideoAvatarGeneratorState, LoomPixelImage?), NoError> {
    return signal |> mapToQueue { state -> Signal<(VideoAvatarGeneratorState, LoomPixelImage?), NoError> in
        guard let path = state.thumbnailPath(includeCompleted: includeCompleted) else { return .single((state, nil)) }
        return isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (state, $0) }
    }
}
