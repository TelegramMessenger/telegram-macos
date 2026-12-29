import TelegramCore
import ChatCore
import TelegramUtils

extension ChatMessageFullDate {
    internal static let document = ChatPresentationDocument("chat.history.stamp-tooltip", bundle: .module)

    var text: String {
        Self.document.value("fullDate", [facts], slot: "text")?.asString ?? ""
    }

    var tooltip: String {
        Self.document.value("tooltip", [facts], slot: "text")?.asString ?? ""
    }
}

extension ChatMessageFullDate {
    func autoDeleteTooltip(_ attribute: AutoremoveTimeoutMessageAttribute?, now: Int32) -> String? {
        guard let attribute, let begin = attribute.countdownBeginTime else { return nil }
        let left = Int(begin) + Int(attribute.timeout) - Int(now)
        guard left >= 0 else { return nil }
        var facts = self
        facts.autoDeleteIn = smartTimeleftText(left)
        return facts.tooltip
    }
}
