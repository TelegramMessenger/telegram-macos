import Foundation
import ChatPermissions
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import ChatModeTypes
import InputView

extension ChatInteraction: ChatInteractionProtocol {
    public var presentationPeer: Peer? {
        return self.presentation.peer
    }
    public var presentationCachedData: (any CachedPeerData)? {
        return self.presentation.cachedData
    }
    public var presentationSlowMode: SlowMode? {
        return self.presentation.slowMode
    }
    public var presentationSendPaidMessageStars: StarsAmount? {
        return self.presentation.sendPaidMessageStars
    }
    public var presentationIsNormalState: Bool {
        return self.presentation.state == .normal
    }
    public var stickerPresentationUpdates: Signal<ChatStickerPresentation, NoError> {
        presentationUpdates |> map { update in
            let state = update.value
            let restriction = state.peer.flatMap { permissionText(from: $0, for: .banSendStickers, cachedData: state.cachedData) }
            return ChatStickerPresentation(hasPeer: state.peer != nil, restriction: restriction,
                                           canSchedule: state.sendPaidMessageStars == nil, animated: update.animated)
        }
    }
    public func sendFile(_ file: TelegramMediaFile, silent: Bool, query: String?, scheduled: Bool, collectionId: ItemCollectionId?) {
        self.sendAppFile(file, silent, query, scheduled, collectionId, nil, nil)
    }
    public func setIsEmojiSection(_ value: Bool) {
        self.update({ $0.withUpdatedIsEmojiSection(value) })
    }
}
