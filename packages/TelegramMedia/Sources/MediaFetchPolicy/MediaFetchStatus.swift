import TelegramMediaResources
import SwiftSignalKit
import TelegramContext
import TelegramCore

func resolveChatMessageFileStatus(messageId: EngineMessage.Id, file: TelegramMediaFile, fetchStatus: (FetchManagerCategory, EngineMessage.Id, TelegramMediaResource) -> Signal<EngineMediaResourceStatus, NoError>) -> Signal<EngineMediaResourceStatus, NoError> {
    if let _ = file.resource as? LocalFileReferenceMediaResource {
        return .single(.Local)
    }
    let category = fetchCategoryForFile(file)
    return fetchStatus(category, messageId, file.resource)
}

public func chatMessageFileStatus(context: any AccountContextProtocol, messageId: EngineMessage.Id, file: TelegramMediaFile) -> Signal<EngineMediaResourceStatus, NoError> {
    return resolveChatMessageFileStatus(messageId: messageId, file: file) { category, messageId, resource in
        fetchStatus(context: context, category: category, messageId: messageId, resource: resource)
    }
}
