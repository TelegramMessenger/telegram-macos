import Foundation
import TelegramCore
import TelegramRust

public let emojiShortcutsHandle: UInt64 = telegram_draft_shortcuts(0, [], 0).object ?? 0

public func fixingUndefinedEmojies(_ text: String, entities: [MessageTextEntity]) -> (text: String, entities: [MessageTextEntity]) {
    var input = [UInt8]()
    input.append(counted: text.utf8)
    for entity in entities {
        input.append(littleEndian: Int64(entity.range.lowerBound))
        input.append(littleEndian: Int64(entity.range.upperBound))
    }
    var reply = TelegramRustReader(telegram_draft_fence(1, input, input.count).bytes ?? [])
    guard let fixed = reply.string() else { return (text, entities) }
    return (fixed, entities.map { entity in
        let lower = Int(truncatingIfNeeded: reply.u64() ?? 0), upper = Int(truncatingIfNeeded: reply.u64() ?? 0)
        return MessageTextEntity(range: lower ..< max(lower, upper), type: entity.type)
    })
}
