import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit

public protocol DownloadedMediaStoreManager: AnyObject {
    func store(_ media: AnyMediaReference, timestamp: Int32)
}

public func storeDownloadedMedia(storeManager: DownloadedMediaStoreManager?, media: AnyMediaReference) -> Signal<Never, NoError> {
    guard case let .message(message, _) = media, let timestamp = message.timestamp else {
        return .complete()
    }
    
    return Signal { [weak storeManager] subscriber in
        storeManager?.store(media, timestamp: timestamp)
        subscriber.putCompletion()
        return EmptyDisposable
    }
}
