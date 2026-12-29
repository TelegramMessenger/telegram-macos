import TelegramCore
import SwiftSignalKit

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

public func webAppPermissionsState(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<WebAppPermissionsState?, NoError> {
    let key = EngineItemCacheEntryId.key(peerId.id._internalGetInt64Value())
    return engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, id: key))
    |> map { $0?.get(WebAppPermissionsState.self) }
}

public func updateWebAppPermissionsStateInteractively(engine: TelegramEngine, peerId: EnginePeer.Id, _ f: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
    let key = EngineItemCacheEntryId.key(peerId.id._internalGetInt64Value())
    return engine.itemCache.update(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, id: key, f)
}
