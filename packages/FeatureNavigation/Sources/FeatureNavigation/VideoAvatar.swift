import Foundation
import LoomApp; import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages

public enum VideoAvatarState: Equatable {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error

    public func thumbnailPath(includeCompleted: Bool) -> String? {
        switch self {
        case let .start(thumb): return thumb
        case let .complete(thumb, _, _): return includeCompleted ? thumb : nil
        case .progress, .error: return nil
        }
    }
}

public extension AppAction {
    static var featureSelectVideoAvatar: AppAction<(path: String, caption: String, signal: (Signal<VideoAvatarState, NoError>) -> Void, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?), Void> { .init("feature.selectVideoAvatar") }
    static var featureShowAvatarConstructor: AppAction<(window: PlatformWindow?, photo: (Signal<LoomPixelImage, NoError>) -> Void, video: (Signal<VideoAvatarState, NoError>) -> Void), Void> { .init("feature.showAvatarConstructor") }
    static var featurePickAccountAvatar: AppAction<(call: LoomCall, kind: String, videoTitle: String), Void> { .init("feature.pickAccountAvatar") }
}

public func prepareAvatarVideoImages(_ signal: Signal<VideoAvatarState, NoError>, includeCompleted: Bool = false) -> Signal<(VideoAvatarState, LoomPixelImage?), NoError> {
    return signal |> mapToQueue { state -> Signal<(VideoAvatarState, LoomPixelImage?), NoError> in
        guard let path = state.thumbnailPath(includeCompleted: includeCompleted) else { return .single((state, nil)) }
        return isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (state, $0) }
    }
}
