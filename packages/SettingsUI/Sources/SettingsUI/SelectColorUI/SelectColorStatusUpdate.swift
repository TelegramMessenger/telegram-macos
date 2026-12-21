import SwiftSignalKit
import TelegramCore
import TelegramContext

enum SelectColorSaveError {
    case generic
}

extension StarGift.UniqueGift {
    var modelFile: TelegramMediaFile? {
        for attribute in self.attributes {
            if case let .model(_, file, _, _) = attribute { return file }
        }
        return nil
    }

    var patternFile: TelegramMediaFile? {
        for attribute in self.attributes {
            if case let .pattern(_, file, _) = attribute { return file }
        }
        return nil
    }
}

enum SelectColorStatusUpdate {
    static func accountUpdateSignals(
        context: any AccountContextProtocol,
        peer: EnginePeer,
        nameColor: PeerColor,
        backgroundEmojiId: Int64?,
        profileColor: PeerNameColor?,
        profileBackgroundEmojiId: Int64?,
        emojiStatus: PeerEmojiStatus?,
        emojiStatusGift: StarGift.UniqueGift?
    ) -> [Signal<Never, SelectColorSaveError>] {
        [
            context.engine.accountData.updateNameColorAndEmoji(
                nameColor: nameColor.getUpdate(backgroundEmojiId),
                profileColor: profileColor,
                profileBackgroundEmojiId: profileBackgroundEmojiId
            ) |> ignoreValues |> mapError { _ in .generic },
            request(context: context, peer: peer, status: emojiStatus, gift: emojiStatusGift),
        ]
    }

    static func request(context: any AccountContextProtocol, peer: EnginePeer, status: PeerEmojiStatus?, gift: StarGift.UniqueGift?) -> Signal<Never, SelectColorSaveError> {
        guard status != peer.emojiStatus else { return .complete() }
        let engine = context.engine
        let isAccount = peer.id == context.peerId && peer._asPeer() is TelegramUser
        let isChannel = peer._asPeer() is TelegramChannel
        guard isAccount || isChannel else { return .fail(.generic) }
        guard let status else {
            return isAccount
                ? (engine.accountData.setEmojiStatusWithResult(file: nil, expirationDate: nil) |> mapError { _ in .generic })
                : (engine.peers.updatePeerEmojiStatus(peerId: peer.id, fileId: nil, expirationDate: nil) |> mapError { _ in .generic })
        }
        switch status.content {
        case let .emoji(fileId):
            if isChannel {
                return engine.peers.updatePeerEmojiStatus(peerId: peer.id, fileId: fileId, expirationDate: status.expirationDate) |> mapError { _ in .generic }
            }
            return context.inlinePacksContext.load(fileId: fileId)
                |> then(.single(nil))
                |> take(1)
                |> castError(SelectColorSaveError.self)
                |> mapToSignal { file -> Signal<Never, SelectColorSaveError> in
                    guard let file, file.fileId.id == fileId, file.isCustomEmoji else { return .fail(.generic) }
                    return engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: status.expirationDate) |> mapError { _ in .generic }
                }
        case let .starGift(id, _, _, _, _, _, _, _, _):
            guard let gift, gift.id == id, (gift.owner?.peerId ?? gift.hostPeerId) == peer.id else { return .fail(.generic) }
            return isAccount
                ? (engine.accountData.setStarGiftStatusWithResult(starGift: gift, expirationDate: status.expirationDate) |> mapError { _ in .generic })
                : (engine.peers.updatePeerStarGiftStatus(peerId: peer.id, starGift: gift, expirationDate: status.expirationDate) |> mapError { _ in .generic })
        }
    }
}
