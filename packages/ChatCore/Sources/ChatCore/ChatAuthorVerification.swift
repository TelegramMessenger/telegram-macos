import Colors; import Foundation
import TelegramCore
import TelegramTheme

public struct ChatAuthorVerification {
    public static let spacing: CGFloat = 4

    public static func peer(author: EngineRawPeer?, chatId: EnginePeer.Id, displaysAuthor: Bool) -> EngineRawPeer? {
        displaysAuthor && author?.id != chatId && author?.verificationIconFileId != nil ? author : nil
    }

    public static func color(incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme) -> PlatformColor {
        return presentation.chat.bubble(incoming, bubbled).link
    }

    public static func size(for peer: EngineRawPeer?) -> CGSize? {
        guard let peer else { return nil }
        return ChatHistoryStatus.rect(ChatHistoryStatus.plan("authorVerification", .bool(peer.verificationIconFileId != nil))?["bounds"])?.size
    }
    public static func inset(for peer: EngineRawPeer?) -> CGFloat { size(for: peer).map { $0.width + spacing } ?? 0 }
}
