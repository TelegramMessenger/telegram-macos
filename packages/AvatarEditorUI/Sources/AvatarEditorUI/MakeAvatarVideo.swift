import FeatureNavigation
import LoomCore
import SwiftSignalKit

public func makeAvatarVideo(_ object: MediaObjectToAvatar, updatePhoto: @escaping(Signal<LoomPixelImage, NoError>) -> Void, updateVideo: @escaping(Signal<VideoAvatarState, NoError>) -> Void) {
    
    switch object.object.foreground.type {
    case .emoji, .sticker:
        updatePhoto(object.start() |> mapToSignal { value in
            guard case let .image(image)? = value.result else { return .complete() }
            return .single(image)
        })
    default:
        updateVideo(object.start() |> map { value in
            switch (value.result, value.status) {
            case let (.video(path, thumb)?, _):
                return .complete(thumb: thumb, video: path, keyFrame: nil)
            case let (nil, .initializing(thumb)?):
                return .start(thumb: thumb)
            case let (nil, .converting(progress)?):
                return .progress(progress)
            default:
                return .error
            }
        })
    }
}
