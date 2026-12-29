import Foundation
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TelegramUtils

public enum ChatServicePresentation {
    private static let document = LoomDocumentEvaluator(id: "chat.service.presentation", document: try? LoomScreenSource.bundled(id: "chat.service.presentation", bundle: .module).bundledDocument(),
                                                        environment: { LoomStrings.shared }, libraries: .standard, trust: .app)

    public static func resolve(_ handler: String, _ facts: [String: Value] = [:]) -> Value? {
        document.value(handler, facts.isEmpty ? [] : [.record(facts)], slot: "output")
    }

    public static func text(_ handler: String, _ facts: [String: Value] = [:]) -> String? {
        resolve(handler, facts)?.asString
    }

    public static func record(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(handler, facts) else { return nil }
        return record
    }

    public static func peers(_ ids: [EnginePeer.Id], in message: EngineRawMessage) -> Value {
        .list(ids.enumerated().map { index, id in
            .record(["index": .int(index), "id": .string("\(id.toInt64())"), "available": .bool(message.peers[id] != nil)])
        })
    }

    public static func members(_ action: TelegramMediaActionType, in message: EngineRawMessage, by author: String, byAccount: Bool, names: ([EnginePeer.Id]) -> String) -> String? {
        let common: [String: Value] = ["author": .string(author), "byAccount": .bool(byAccount), "channel": .bool(message.peers[message.id.peerId]?.isChannel == true)]
        func change(_ ids: [EnginePeer.Id], adding: Bool) -> String? {
            record("memberChange", common.merging(["adding": .bool(adding), "authorId": message.author.map { .string("\($0.id.toInt64())") } ?? .null,
                                                   "members": peers(ids, in: message), "names": .string(names(ids))]) { $1 })?["text"]?.asString
        }
        func notice(_ kind: String) -> String? { text("memberNotice", common.merging(["kind": .string(kind)]) { $1 }) }
        switch action {
        case let .addedMembers(ids): return change(ids, adding: true)
        case let .removedMembers(ids): return change(ids, adding: false)
        case .joinedByLink: return notice("joinedByLink")
        case .joinedByRequest: return notice("joinedByRequest")
        case .peerJoined: return notice("joinedTelegram")
        case .joinedChannel: return text("joinedChannel")
        case .joinedViaCommunity: return record("joinedViaCommunity", common)?["text"]?.asString
        case let .groupCreated(title): return record("groupCreated", common.merging(["title": .string(title)]) { $1 })?["text"]?.asString
        case let .groupCreatorChange(change):
            return text("creatorChanged", common.merging(["pending": .bool(change.kind == .pending), "target": .string(names([change.targetPeerId]))]) { $1 })
        default: return nil
        }
    }

    public static func suggestedPost(_ action: TelegramMediaActionType, in message: EngineRawMessage, accountPeerId: EnginePeer.Id) -> String? {
        let peer = message.peers[message.id.peerId] as? TelegramChannel
        let linked = peer?.linkedMonoforumId.flatMap { message.peers[$0] as? TelegramChannel }
        let canManage = Value.bool(linked?.hasPermission(.manageDirect) == true)
        switch action {
        case let .suggestedPostSuccess(amount):
            return text("suggestedPostSuccess", ["channel": .string(peer?.title ?? ""), "amount": .string(amount.fullyFormatted)])
        case let .suggestedPostRefund(info):
            return text("suggestedPostRefund", ["userInitiated": .bool(info.isUserInitiated), "monoforum": .bool(peer?.isMonoForum == true), "canManageLinked": canManage])
        case let .suggestedPostApprovalStatus(status):
            var facts: [String: Value] = ["peer": .string((linked ?? peer)?.title ?? ""), "canManage": canManage, "incoming": .bool(message.effectivelyIncoming(accountPeerId))]
            switch status {
            case let .approved(timestamp, amount):
                facts["approved"] = .bool(true)
                facts["date"] = timestamp.map { .int(Int($0)) }
                facts["amount"] = amount.flatMap { $0.amount.value > 0 ? .string($0.fullyFormatted) : nil }
                facts["currency"] = amount.map { .string($0.currency == .ton ? "ton" : "stars") }
            case let .rejected(.lowBalance(needed), _):
                facts["lowBalance"] = .bool(true)
                facts["currency"] = .string(needed.currency == .ton ? "ton" : "stars")
            case let .rejected(.generic, comment):
                facts["comment"] = comment.map(Value.string)
            }
            return text("suggestedPostStatus", facts)
        default: return nil
        }
    }

    public static func sharing(_ action: TelegramMediaActionType, in message: EngineRawMessage, by author: String, byAccount: Bool, context: (any AccountContextProtocol)?) -> LoomRecord? {
        var facts: [String: Value] = ["author": .string(author), "byAccount": .bool(byAccount)]
        if case let .copyProtectionRequest(expired, previous, disabled) = action {
            facts["privateChat"] = .bool(message.id.peerId.namespace == Namespaces.Peer.CloudUser)
            facts["incoming"] = .bool(message.flags.contains(.Incoming))
            facts["previous"] = .bool(previous)
            facts["disabled"] = .bool(disabled)
            facts["expired"] = .bool(expired)
            facts["period"] = .int(Int(context?.appConfiguration.getGeneralValue("no_forwards_request_expire_period", orElse: 86400) ?? 86400))
            facts["timestamp"] = .int(Int(message.timestamp))
            facts["now"] = .int(Int(context?.timestamp ?? Int32(Date().timeIntervalSince1970)))
        } else if case let .copyProtectionToggle(_, disabled) = action {
            facts["disabled"] = .bool(disabled)
        }
        return record("copyProtection", facts)
    }
}
