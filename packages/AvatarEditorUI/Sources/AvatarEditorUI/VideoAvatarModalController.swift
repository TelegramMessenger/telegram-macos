import AVFoundation
import SwiftSignalKit
import TelegramContext

public enum VideoAvatarGeneratorState : Equatable {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error
}

public func selectVideoAvatar(context: any AccountContextProtocol, path: String, localize: String, quality: String = AVAssetExportPresetMediumQuality, signal:@escaping(Signal<VideoAvatarGeneratorState, NoError>)->Void, confirm: ((Signal<URL, NoError>, @escaping()->Void)->Void)? = nil) {
    VideoAvatarLoomLibrary.present(context: context, path: path, caption: localize, quality: quality, signal: signal, confirm: confirm)
}
