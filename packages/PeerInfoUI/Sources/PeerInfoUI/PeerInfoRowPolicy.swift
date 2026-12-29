import InputDataUI
import LoomCore
import TelegramCore
import TelegramUtils

protocol PeerInfoPolicy { static var document: String { get } }

extension PeerInfoPolicy {
    static func resolve(_ action: String, _ input: LoomRecord) -> Value {
        PeerInfoStructure.resolve(action, .record(input), document: document, environment: LoomStrings.shared)
    }

    static func record(_ action: String, _ input: LoomRecord) -> LoomRecord {
        PeerInfoStructure.record(action, input, document: document, environment: LoomStrings.shared)
    }
}

enum PeerInfoRowPolicy: PeerInfoPolicy {
    static let document = "peer.info.row-policy"

    static func birthday(_ birthday: TelegramBirthday) -> (text: String, gift: Bool) {
        let plan = record("birthday", [
            "date": .string(birthday.formatted), "years": birthday.yearsSince().map(Value.int) ?? .null,
            "today": .bool(birthday.isToday), "tomorrow": .bool(birthday.isTomorrow()), "yesterday": .bool(birthday.isYesterday()),
        ])
        return (plan["text"]?.asString ?? "", plan["gift"] == .bool(true))
    }

    static func shareLink(prefix: String, address: String?, peer: String, thread: String? = nil, invitation: String? = nil) -> String {
        resolve("share", [
            "prefix": .string(prefix), "address": address.map(Value.string) ?? .null, "peer": .string(peer),
            "thread": thread.map(Value.string) ?? .null, "invitation": invitation.map(Value.string) ?? .null,
        ]).asString ?? ""
    }
}
