import TelegramCore
import Postbox
import SwiftSignalKit
import DataUsageUI
import TelegramMedia
import FeatureScreensUI
import ChatModeTypes
import InputView
import TelegramTheme
import TelegramUtils

final class DataUsageAddExceptionCallbackObject : ShareObject {
    private let callback:([PeerId])->Signal<Never, NoError>
    private let category: CacheStorageSettings.PeerStorageCategory
    init(_ context: AccountContext, category: CacheStorageSettings.PeerStorageCategory, excluded: Set<PeerId>, callback:@escaping([PeerId])->Signal<Never, NoError>) {
        self.callback = callback
        self.category = category
        let excludeSelf = category == .groups || category == .channels
        super.init(context, excludePeerIds: excludeSelf ? excluded.union([context.peerId]) : excluded)
    }
    
    override var hasFolders: Bool {
        return false
    }
    
    
    override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        return nil
    }
    
    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        if excludePeerIds.contains(peer.id) {
            return false
        }
        switch category {
        case .privateChats:
            return peer.isBot || peer.isUser
        case .groups:
            return peer.isGroup || peer.isSupergroup || peer.isGigagroup
        case .channels:
            return peer.isChannel
        case .stories:
            return peer.isUser
        }
    }
    
    override var showsPresence: Bool { false }
    
    override var hasCaptionView: Bool {
        return false
    }
    
    override var multipleSelection: Bool {
        return false
    }
    override var mutableSelection: Bool {
        return false
    }
    override var hasInteraction: Bool {
        return false
    }
    override var selectTopics: Bool {
        return false
    }
    
    override var searchPlaceholderKey: String {
        return "SearchField.Search"
    }
    
    override func perform(to peerIds:[PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }
}

func installDataUsageUIHooks() {
    DataUsageHooks.install(DataUsageHooks(
        playOrToggleAudio: { context, message, file, name, performer in
            AudioPlayerUIHooks.shared.playOrToggle(message, context) {
                let wrapper = APSingleWrapper(resource: file.resource, name: name, performer: performer, duration: file.duration, id: APEntryId.message(message))
                return APSingleResourceController(context: context, wrapper: wrapper, streamable: true, volume: FastSettings.volumeRate)
            }?.start()
        }
    ))
}
