import ChatCore
import TelegramUtils
import Foundation; import FoundationUtils
import TelegramCore
import TelegramContext
import LoomCore
import InputView
import ChatModeTypes

extension ChatCompactChrome {
    struct Edit {
        let label: ChatHostSelectableText?
        let date: Int32?
    }

    static func edit(_ messages: [EngineRawMessage], interaction: ChatInteraction, look: ChatHistoryStatus.Look) -> Edit? {
        guard let message = messages.first else { return nil }
        let attribute = messages.compactMap(\.editedAttribute).min(by: { $0.date < $1.date })
        let facts: Value
        if let attribute {
            facts = editFacts(attribute, message: message, interaction: interaction)
        } else if message.isImported, let info = message.forwardInfo {
            facts = ["imported": .bool(true), "sent": .int(Int(info.date)), "timestamp": .int(Int(message.timestamp)),
                     "now": .int(Int(interaction.interactionContext.timestamp))]
        } else {
            return nil
        }
        let title = ChatMessageFullDate.document.value("edit", [facts], slot: "text")?.asString
        return Edit(label: title.flatMap { line(ChatTextSpans($0, color: look.ink, font: look.font), interactions: TextViewInteractions()) }, date: attribute?.date)
    }

    private static func editFacts(_ attribute: EditedMessageAttribute, message: EngineRawMessage, interaction: ChatInteraction) -> Value {
        let context = interaction.interactionContext
        let date = ChatCompactEditClock.date(editedAt: attribute.date, timeDifference: context.timeDifference)
        let primary = context.appConfiguration.getBoolValue("message_primary_edited_date", orElse: false)
        return ["hidden": .bool(attribute.isHidden), "log": .bool(interaction.isLogInteraction), "scheduled": .bool(message.isScheduledMessage),
                "saved": .bool(message.id.peerId == context.peerId), "primary": .bool(primary), "clock": primary ? .string(DateSelectorUtil.chatDateFormatter.string(from: date)) : .null,
                "today": .bool(Calendar.current.isDateInToday(date)), "yesterday": .bool(Calendar.current.isDateInYesterday(date)),
                "lastSeen": primary ? .string(DateUtils.string(forLastSeen: ChatCompactEditClock.second(editedAt: attribute.date, timeDifference: context.timeDifference))) : .null]
    }

    static func stampTime(_ message: EngineRawMessage, group: [EngineRawMessage] = [], interaction: ChatInteraction, date: Date, text: Bool = false, sticker: Bool = false) -> String {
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
}
