import Foundation
import TelegramCore

public extension EngineRawMessage {
    func isIncoming(_ account: Account, _ isBubbled: Bool) -> Bool {
        if isBubbled, let peer = coreMessageMainPeer(self) {
            if peer.isSupergroup, self.author?.id == account.peerId {
                return false
            }
        }
        
        return effectivelyIncoming(account.peerId)
    }
}

public extension TelegramMediaFile {
    var stickerReference:StickerPackReference? {
        for attr in attributes {
            if case let .Sticker(_, reference, _) = attr {
                return reference
            }
        }
        return nil
    }
    var stickerText:String? {
        for attr in attributes {
            if case let .Sticker(displayText, _, _) = attr {
                return displayText
            }
        }
        return nil
    }
    var isEmojiAnimatedSticker: Bool {
        guard let fileName else { return false }
        return fileName.hasPrefix("telegram-animoji") && fileName.hasSuffix("tgs") && isSticker
    }

    var animatedEmojiFitzModifier: Int32? {
        guard isEmojiAnimatedSticker, let modifier = stickerText?.basicEmoji.1?.unicodeScalars.first else { return nil }
        return Int32(modifier.value) - 0x1f3fb
    }
}

public extension TelegramThemeSettings {
    var desc: String {
        let wString: String
        if let wallpaper = self.wallpaper {
            wString = "\(wallpaper)"
        } else {
            wString = ""
        }
        let colors = messageColors.map { "\($0)" }.split(separator: "-").joined()
        return "\(self.accentColor)-\(self.baseTheme)-\(colors)-\(wString)"
    }
}

public func coreMessageMainPeer(_ message: EngineRawMessage) -> EngineRawPeer? {
    guard let peer = message.peers[message.id.peerId] else {
        return nil
    }
    if let secretChat = peer as? TelegramSecretChat {
        return message.peers[secretChat.regularPeerId]
    }
    return peer
}
