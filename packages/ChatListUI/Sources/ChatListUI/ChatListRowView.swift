import LoomApp; import Foundation
import InputDataUI
import TelegramCore
import TelegramTheme

extension EngineChatList.ForumTopicData {
    public var effectiveTitle: String {
        if let threadPeer {
            return threadPeer._asPeer().displayTitle
        } else {
            return self.title
        }
    }
}

enum ChatListBadgeTemplates {
    private static func template(_ image: LoomImage?) -> LoomPixelImage? { image?.cgImage(scale: System.backingScale) }

    static let gram = template(TelegramVectorIcons.named("Icon_ChatList_GramBadgeBackground"))
    static let gramStar = template(TelegramVectorIcons.named("Icon_ChatList_GramBadgeForeground"))
    static let assistant = Hosts.current.symbol("sparkles", color: .black, size: 11, weight: .semibold)
}
