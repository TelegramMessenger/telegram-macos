import TelegramCore
import Postbox
import SwiftSignalKit

public protocol DownloadedMediaStoreManager: AnyObject {
    func store(_ media: AnyMediaReference)
}

func storeDownloadedMedia(storeManager: DownloadedMediaStoreManager?, media: AnyMediaReference) -> Signal<Never, NoError> {
    guard case let .message(message, _) = media, message.timestamp != nil else {
        return .complete()
    }
    
    return Signal { [weak storeManager] subscriber in
        storeManager?.store(media)
        subscriber.putCompletion()
        return EmptyDisposable
    }
}
