import Colors; import Foundation
import TelegramCore
import InlineStickerLayer
import TelegramTheme

public struct ChatAuthorVerification {
    public static let spacing: CGFloat = 4

    public static func peer(author: EngineRawPeer?, chatId: EnginePeer.Id, displaysAuthor: Bool) -> EngineRawPeer? {
        guard displaysAuthor, let author, author.id != chatId, author.verificationIconFileId != nil else { return nil }
        return author
    }

    public static func color(incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme) -> PlatformColor {
        return presentation.chat.bubble(incoming, bubbled).link
    }

    public static func inset(for peer: EngineRawPeer?) -> CGFloat {
        guard let peer, let size = PremiumStatusControl.controlSize(peer, false, left: true) else { return 0 }
        return size.width + spacing
    }
}
