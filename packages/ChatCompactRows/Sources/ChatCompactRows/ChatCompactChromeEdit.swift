import ChatCore
import ChatDrawnRows
import TelegramUtils
import ObjcUtils
import Postbox
import TelegramCore
import TelegramContext
import LoomCore
import InputView
import ChatModeTypes

extension ChatCompactChrome {
    public struct Edit {
        public let label: ChatHostSelectableText?
        public let frame: CGRect?
        public let lead: CGFloat
        public let date: Int32
    }

    public static func edit(_ message: Message, interaction: ChatInteraction, look: ChatHistoryStatus.Look, lead: CGFloat, group: [Message] = []) -> Edit?? {
        guard let attribute = group.compactMap(\.editedAttribute).min(by: { $0.date < $1.date }) ?? message.editedAttribute else { return .some(nil) }
        let facts = editFacts(attribute, message: message, interaction: interaction)
        guard let title = ChatMessageFullDate.document.value("edit", [facts], slot: "text")?.asString else {
            return Edit(label: nil, frame: nil, lead: lead, date: attribute.date)
        }
        let string = ChatTextSpans(title, color: look.ink, font: look.font)
        guard let label = line(string, interactions: TextViewInteractions()),
              let plan = ChatHistoryStatus.plan("edit", ["label": ChatHistoryStatus.size(label.layoutSize), "lead": .double(Double(lead)),
                                                         "height": .double(Double(ChatCompactRowGeometry.rightHeight)), "m": ChatHistoryMetrics.current.status]),
              let rect = ChatHistoryStatus.rect(plan["label"]), let next = plan["lead"]?.asFiniteDouble else { return nil }
        return Edit(label: label, frame: rect, lead: next, date: attribute.date)
    }

    private static func editFacts(_ attribute: EditedMessageAttribute, message: Message, interaction: ChatInteraction) -> Value {
        let context = interaction.interactionContext
        let date = Date(timeIntervalSince1970: TimeInterval(attribute.date))
        let primary = context.appConfiguration.getBoolValue("message_primary_edited_date", orElse: false)
        return ["hidden": .bool(attribute.isHidden), "log": .bool(interaction.isLogInteraction), "scheduled": .bool(message.isScheduledMessage),
                "saved": .bool(message.id.peerId == context.peerId), "primary": .bool(primary), "clock": primary ? .string(DateSelectorUtil.chatDateFormatter.string(from: date)) : .null,
                "today": .bool(Calendar.current.isDateInToday(date)), "yesterday": .bool(Calendar.current.isDateInYesterday(date)),
                "lastSeen": primary ? .string(DateUtils.string(forLastSeen: attribute.date)) : .null]
    }

    public static func stampTime(_ message: Message, group: [Message] = [], interaction: ChatInteraction, date: Date, text: Bool = false, sticker: Bool = false) -> String {
        let edit = group.compactMap(\.editedAttribute).min(by: { $0.date < $1.date }) ?? message.editedAttribute
        let bot = message.inlineBotAttribute.flatMap { attribute in attribute.peerId.flatMap { message.peers[$0].map { attribute.title ?? $0.displayTitle } } }
        let clock = DateSelectorUtil.chatDateFormatter.string(from: date)
        let facts: Value = ["clock": .string(clock), "untilOnline": .bool(message.timestamp == scheduleWhenOnlineTimestamp),
                            "text": .bool(text), "sticker": .bool(sticker), "scheduled": .bool(interaction.mode == .scheduled),
                            "queued": .bool(text && message.attributes.contains { $0 is ChatQueuedMessageAttribute }),
                            "period": message.scheduleRepeatPeriod.map { .int(Int($0)) } ?? .null, "bot": bot.map(Value.string) ?? .null,
                            "edit": edit.map { editFacts($0, message: message, interaction: interaction) } ?? .null]
        return ChatMessageFullDate.document.value("stamp", [facts], slot: "text")?.asString ?? clock
    }

    public static func addEdit(_ edit: Edit, stamp: CGRect) -> ChatLoomTextBubble.Text?? {
        guard let label = edit.label, let rect = edit.frame else { return .some(nil) }
        let origin = rect.offsetBy(dx: stamp.minX, dy: stamp.minY)
        guard ChatLoomTextBubble.valid(origin) else { return nil }
        return ChatLoomTextBubble.Text(label, drawingSize: label.host.size, origin: origin.origin)
    }
}
