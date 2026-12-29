import TelegramMediaImages
import TelegramMediaResources
import SwiftSignalKit
import TelegramContext
import TelegramCore

func resolveChatMessageFileStatus(messageId: EngineMessage.Id, file: TelegramMediaFile, useVideoThumb: Bool, fetchStatus: (FetchManagerCategory, EngineMessage.Id, TelegramMediaResource) -> Signal<EngineMediaResourceStatus, NoError>) -> Signal<EngineMediaResourceStatus, NoError> {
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

public func chatMessageFileStatus(context: any AccountContextProtocol, messageId: EngineMessage.Id, file: TelegramMediaFile, useVideoThumb: Bool = false) -> Signal<EngineMediaResourceStatus, NoError> {
    return resolveChatMessageFileStatus(messageId: messageId, file: file, useVideoThumb: useVideoThumb) { category, messageId, resource in
        fetchStatus(context: context, category: category, messageId: messageId, resource: resource)
    }
}
