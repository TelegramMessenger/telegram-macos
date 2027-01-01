import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils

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
    static func request(_ action: String?, context: any AccountContextProtocol, peer: EnginePeer, status: PeerEmojiStatus?, gift: StarGift.UniqueGift?) -> Signal<Never, SelectColorSaveError> {
        let engine = context.engine
        switch action {
        case "none": return .complete()
        case "channelEmoji":
            return engine.peers.updatePeerEmojiStatus(peerId: peer.id, fileId: status?.fileId, expirationDate: status?.expirationDate) |> mapError { _ in .generic }
        case "accountEmoji":
            guard let status else { return engine.accountData.setEmojiStatusWithResult(file: nil, expirationDate: nil) |> mapError { _ in .generic } }
            let fileId = status.fileId
            return EmojiFrames.file(id: fileId, context: context)
                |> then(.single(nil))
                |> take(1)
                |> castError(SelectColorSaveError.self)
                |> mapToSignal { file -> Signal<Never, SelectColorSaveError> in
                    guard let file, file.fileId.id == fileId, file.isCustomEmoji else { return .fail(.generic) }
                    return engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: status.expirationDate) |> mapError { _ in .generic }
                }
        case "accountGift":
            guard let gift else { return .fail(.generic) }
            return engine.accountData.setStarGiftStatusWithResult(starGift: gift, expirationDate: status?.expirationDate) |> mapError { _ in .generic }
        case "channelGift":
            guard let gift else { return .fail(.generic) }
            return engine.peers.updatePeerStarGiftStatus(peerId: peer.id, starGift: gift, expirationDate: status?.expirationDate) |> mapError { _ in .generic }
        default: return .fail(.generic)
        }
    }
}
