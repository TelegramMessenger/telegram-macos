import TelegramContext
import TelegramMedia
import TelegramMediaResources
import SwiftSignalKit
import TelegramCore

func chatMusicFetchStatus(context: any AccountContextProtocol, message: EngineRawMessage, file: TelegramMediaFile) -> Signal<EngineMediaResourceStatus, NoError> {
    guard let fetchManager = accountFetchManager(for: context), !(file.resource is LocalFileReferenceMediaResource) else {
        return .single(.Local)
    }
    return fetchManager.fetchStatus(category: .file, location: .chat(message.id.peerId), locationKey: .messageId(message.id), resource: file.resource,
                                    reportExternalFetches: false)
}
