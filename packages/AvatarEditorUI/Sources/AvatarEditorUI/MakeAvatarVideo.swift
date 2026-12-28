import FeatureNavigation
import LoomCore
import SwiftSignalKit

public func makeAvatarVideo(_ object: MediaObjectToAvatar, updatePhoto: @escaping(Signal<LoomPixelImage, NoError>) -> Void, updateVideo: @escaping(Signal<VideoAvatarState, NoError>) -> Void) {
    
    switch object.object.foreground.type {
    case .emoji, .sticker:
        updatePhoto(object.start() |> mapToSignal { value in
            guard case let .image(image) = value else { return .complete() }
            return .single(image)
        })
    default:
        updateVideo(object.start() |> map { value in
            guard case let .video(state) = value else { return .error }
            return state
        })
    }
}
