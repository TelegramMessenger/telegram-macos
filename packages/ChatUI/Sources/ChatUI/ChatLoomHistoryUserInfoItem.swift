import Colors
import Foundation
import ChatCore
import ChatHistoryModel
import HostedRows
import LoomCore
import TelegramTheme
import TelegramUtils

final class ChatLoomHistoryUserInfoItem: HostedRowItem {
    private static let document = ChatPresentationDocument("chat.history.user-info", bundle: .module)
    private let content: ChatUserInfoCardContent
    private weak var interaction: ChatInteraction?
    private var metrics: Value
    private(set) var layout: LoomRecord

    var presentationTheme: TelegramPresentationTheme { content.theme }
    var liteBlur: Bool { interaction?.interactionContext.isLite(.blur) == true }

    static func plan(_ handler: String, _ arguments: [Value]) -> LoomRecord {
        guard case let .record(plan)? = document.value(handler, arguments, slot: "plan") else {
            preconditionFailure("Missing sender information layout")
        }
        return plan
    }

    init?(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction) {
        guard let content = ChatUserInfoCardContent(entry: entry, interaction: interaction) else { return nil }
        self.content = content
        self.interaction = interaction
        metrics = ChatHistoryMetrics.current.userInfo
        layout = Self.plan("measure", [content.facts, metrics])
        super.init(size, stableId: entry.stableId)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let next = ChatHistoryMetrics.current.userInfo
        if metrics != next {
            metrics = next
            layout = Self.plan("measure", [content.facts, next])
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    override var height: CGFloat { layout.dimension("height") }
    override var accessibilityLabel: String? {
        guard case let .record(title)? = layout["title"] else { return nil }
        return title["text"]?.asString
    }
    override var backdorColor: PlatformColor { .clear }

    func openCommonGroups() {
        if let interaction, layout.dimension("groups") > 0 { content.openCommonGroups(interaction) }
    }
}
