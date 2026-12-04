import Foundation
import LoomCore

public struct TelegramUnavailableArea: Equatable {
    public let name: String
    public let covers: [String]
    public let summary: String

    public init(name: String, covers: [String], summary: String) {
        self.name = name
        self.covers = covers
        self.summary = summary
    }
}

extension TelegramAPICatalog {
    public static let unavailableAreas: [TelegramUnavailableArea] = [
        TelegramUnavailableArea(
            name: "payments",
            covers: ["payment", "pay", "invoice", "wallet", "ton", "crypto", "subscription", "billing", "bank card", "credit card", "money transfer"],
            summary: "Payments, invoices, wallets, TON and subscriptions have no add-on API and are unavailable. Reading the Stars balance (telegram.stars.balance, stars.read) is the closest available thing."
        ),
        TelegramUnavailableArea(
            name: "secretChats",
            covers: ["secret", "secret chat", "hidden chat"],
            summary: "Secret and hidden chats are unavailable to add-ons: " + TelegramAPIErrorCode.secretChatForbidden.summary
        ),
        TelegramUnavailableArea(
            name: "credentials",
            covers: ["phone", "phone number", "password", "passcode", "credential", "login code"],
            summary: "Phone numbers, passwords, passcodes and login codes are unavailable to add-ons; peers expose only public usernames."
        )
    ]

    public static func sampleArgument(_ kind: TelegramReadParameter.Kind) -> Value {
        if let choice = kind.choices.first { return .string(choice) }
        switch kind {
        case .peerId: return .string("peer:2:42")
        case .messageId: return .string("message:2:42:0:7")
        case .mediaId: return .string("media:0:501")
        case .dayDate: return .string("2026-11-23")
        case .messageLink: return .string("https://t.me/design_loom/7")
        case .reactionKey: return .string("🔥")
        case .packName: return .string("BirdsPack")
        case .bool: return .bool(false)
        case .int64: return .string("99")
        case .int32, .integer, .count, .starsCount, .offset, .tzOffset, .analyticsMaxMessages, .topWordsLimit, .contextWindow, .threadDepth, .scheduleTimestamp, .muteDuration:
            return .int(20)
        case .strings: return .list([.string("example")])
        case .int64s: return .list([.string("501")])
        case .peerIds: return .list([.string("peer:2:42")])
        case .messageIds, .nonemptyMessageIds: return .list([.string("message:2:42:0:7")])
        case .pollOptions: return .list([.string("Yes"), .string("No")])
        default: return .string("example")
        }
    }

    public static func sampleResult(_ source: TelegramReadSource) -> Value? {
        let parameters = source.parameters
        let lastRequired = parameters.lastIndex { !$0.omittable } ?? -1
        let values = parameters.prefix(lastRequired + 1).map { sampleArgument($0.kind) }
        guard let arguments = TelegramReadArguments(parameters, Array(values)) else { return nil }
        var first: Value?
        let backend = TelegramReadMockBackend(mode: .populated)
        let cancel = backend.start(source, arguments: arguments, emit: { value in
            if first == nil { first = value }
        }, complete: {})
        cancel()
        return first
    }
}
