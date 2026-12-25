import TelegramMediaImages
import TelegramMediaResources
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

func resolveChatMessageFileStatus(messageId: MessageId, file: TelegramMediaFile, useVideoThumb: Bool, fetchStatus: (FetchManagerCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError>) -> Signal<MediaResourceStatus, NoError> {
    if let _ = file.resource as? LocalFileReferenceMediaResource {
        return .single(.Local)
    }
    let category = fetchCategoryForFile(file)
    if useVideoThumb, let videoThumb = file.videoThumbnails.first {
        return combineLatest(fetchStatus(category, messageId, file.resource), fetchStatus(category, messageId, videoThumb.resource)) |> map { file, thumb in
            switch thumb {
            case .Local, .Fetching, .Paused:
                return thumb
            default:
                return file
            }
        }
    }
    return fetchStatus(category, messageId, file.resource)
}

public func chatMessageFileStatus(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, approximateSynchronousValue _: Bool = false, useVideoThumb: Bool = false) -> Signal<MediaResourceStatus, NoError> {
    return resolveChatMessageFileStatus(messageId: message.id, file: file, useVideoThumb: useVideoThumb) { category, messageId, resource in
        fetchStatus(context: context, category: category, messageId: messageId, resource: resource)
    }
}
