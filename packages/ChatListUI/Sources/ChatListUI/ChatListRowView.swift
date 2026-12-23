import LoomCore; import Foundation
import LoomUI
import TelegramCore
import TelegramTheme
import TelegramUtils

extension EngineChatList.ForumTopicData {
    public var effectiveTitle: String {
        if let threadPeer {
            return threadPeer._asPeer().displayTitle
        } else {
            return self.title
        }
    }
}

enum ChatListTopicBlock {
    static func rects(for lines: [CGRect]) -> [CGRect] {
        var lines = lines
        if lines.count == 2, abs(lines[0].width - lines[1].width) < 40 {
            let width = max(lines[0].width, lines[1].width)
            lines[0].size.width = width
            lines[1].size.width = width
        }
        return lines.map { CGRect(x: 0, y: $0.minY - 3, width: $0.width + 10, height: $0.height + 5) }
    }
}

enum ChatListBadgeTemplates {
    private static func template(_ image: LoomImage?) -> LoomPixelImage? { image?.cgImage(scale: System.backingScale) }

    static let gram = template(TelegramVectorIcons.named("Icon_ChatList_GramBadgeBackground"))
    static let gramStar = template(TelegramVectorIcons.named("Icon_ChatList_GramBadgeForeground"))
    static let assistant: LoomPixelImage? = {
        guard #available(macOS 11.0, *) else { return nil }
        return template(LoomImage(symbol: "sparkles", size: 11, weight: .semibold))
    }()
}
