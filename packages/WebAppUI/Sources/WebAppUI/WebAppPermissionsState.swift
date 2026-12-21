import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramContext

public struct WebAppPermissionsState: Codable {
    public struct Location: Codable {
        public let isRequested: Bool
        public let isAllowed: Bool

        public init(isRequested: Bool, isAllowed: Bool) {
            self.isRequested = isRequested
            self.isAllowed = isAllowed
        }
    }

    public struct EmojiStatus: Codable {
        public let isRequested: Bool

        public init(isRequested: Bool) {
            self.isRequested = isRequested
        }
    }

    public let location: Location?
    public let emojiStatus: EmojiStatus?

    public init(location: Location?, emojiStatus: EmojiStatus?) {
        self.location = location
        self.emojiStatus = emojiStatus
    }
}

public func webAppPermissionsState(context: any AccountContextProtocol, peerId: EnginePeer.Id) -> Signal<WebAppPermissionsState?, NoError> {
    let key = EngineDataBuffer(length: 8)
    key.setInt64(0, value: peerId.id._internalGetInt64Value())
    return context.engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, id: key))
    |> map { $0?.get(WebAppPermissionsState.self) }
}

public func updateWebAppPermissionsStateInteractively(context: any AccountContextProtocol, peerId: EnginePeer.Id, _ f: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: peerId.id._internalGetInt64Value())
    let entryId = ItemCacheEntryId(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, key: key)
    let postbox = context.account.postbox

    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        let disposable = (postbox.transaction { transaction -> Void in
            guard !cancelled.with({ $0 }) else { return }
            let updated = f(transaction.retrieveItemCacheEntry(id: entryId)?.get(WebAppPermissionsState.self))
            guard !cancelled.with({ $0 }) else { return }
            if let updated {
                if let entry = CodableEntry(updated) {
                    transaction.putItemCacheEntry(id: entryId, entry: entry)
                }
            } else {
                transaction.removeItemCacheEntry(id: entryId)
            }
        } |> ignoreValues).start(completed: subscriber.putCompletion)
        return ActionDisposable {
            _ = cancelled.swap(true)
            disposable.dispose()
        }
    }
}
