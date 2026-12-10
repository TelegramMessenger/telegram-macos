import TelegramMediaImages
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources

public func chatMessageFileStatus(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, approximateSynchronousValue: Bool = false, useVideoThumb: Bool = false) -> Signal<MediaResourceStatus, NoError> {
    if let _ = file.resource as? LocalFileReferenceMediaResource {
        return .single(.Local)
    }

    if useVideoThumb, let videoThumb = file.videoThumbnails.first {
        return combineLatest(MediaFetchPolicyHooks.shared.fetchStatus(context, .file, message.id, file.resource), MediaFetchPolicyHooks.shared.fetchStatus(context, .file, message.id, videoThumb.resource)) |> map { file, thumb in
            switch thumb {
            case .Local, .Fetching, .Paused:
                return thumb
            default:
                return file
            }
        }
    }
    return MediaFetchPolicyHooks.shared.fetchStatus(context, .file, message.id, file.resource)
}
