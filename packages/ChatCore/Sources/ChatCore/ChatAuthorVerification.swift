import Colors; import Foundation
import Postbox
import InlineStickerLayer
import TelegramTheme

public struct ChatAuthorVerification {
    public static let spacing: CGFloat = 4

    public static func peer(author: Peer?, chatId: PeerId, displaysAuthor: Bool) -> Peer? {
        guard displaysAuthor, let author, author.id != chatId, author.verificationIconFileId != nil else { return nil }
        return author
    }

    public static func color(incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme) -> PlatformColor {
        return presentation.chat.bubble(incoming, bubbled).link
    }

    public static func inset(for peer: Peer?) -> CGFloat {
        guard let peer, let size = PremiumStatusControl.controlSize(peer, false, left: true) else { return 0 }
        return size.width + spacing
    }
}
