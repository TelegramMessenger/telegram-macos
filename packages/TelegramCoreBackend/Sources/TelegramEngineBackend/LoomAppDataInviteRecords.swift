import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import TelegramCore

package enum LoomAppDataInviteRecords {
    #if DEBUG
    package static let subscriptionPeriod: Int32 = 300
    #else
    package static let subscriptionPeriod: Int32 = 2_592_000
    #endif

    package struct Creator: Equatable {
        package let peer: Peer
        package let count: Int32
        package init(peer: Peer, count: Int32) { (self.peer, self.count) = (peer, count) }

        package static func == (lhs: Creator, rhs: Creator) -> Bool {
            lhs.peer.id == rhs.peer.id && lhs.count == rhs.count
        }
    }

    package struct Importer: Equatable {
        let peer: Peer
        let date: Int32
        let viaFolder: Bool
        package init(peer: Peer, date: Int32, viaFolder: Bool) { (self.peer, self.date, self.viaFolder) = (peer, date, viaFolder) }

        package static func == (lhs: Importer, rhs: Importer) -> Bool {
            lhs.peer.id == rhs.peer.id && lhs.date == rhs.date && lhs.viaFolder == rhs.viaFolder
        }
    }

    package struct Importers: Equatable {
        let count: Int32
        let canLoadMore: Bool
        let items: [Importer]
        package init(count: Int32, canLoadMore: Bool, items: [Importer]) { (self.count, self.canLoadMore, self.items) = (count, canLoadMore, items) }
    }

    package struct CreateSpec: Equatable {
        package let title: String?
        package let expireDate: Int32?
        package let usageLimit: Int32?
        package let requestNeeded: Bool
        package let pricing: StarsSubscriptionPricing?
    }

    package struct EditSpec: Equatable {
        package let title: String?
        package let expireDate: Int32?
        package let usageLimit: Int32?
        package let requestNeeded: Bool?
    }

    package static func createSpec(_ spec: LoomRecord) -> CreateSpec {
        let pricing = spec["stars"]?.asInt.map { StarsSubscriptionPricing(period: subscriptionPeriod, amount: StarsAmount(value: Int64($0), nanos: 0)) }
        return CreateSpec(
            title: spec["title"]?.asString,
            expireDate: spec["expireDate"]?.asInt.map { Int32(clamping: $0) },
            usageLimit: spec["usageLimit"]?.asInt.map { Int32(clamping: $0) },
            requestNeeded: spec["requestNeeded"]?.isTruthy ?? false,
            pricing: pricing
        )
    }

    package static func editSpec(_ spec: LoomRecord) -> EditSpec {
        EditSpec(
            title: spec["title"]?.asString,
            expireDate: spec["expireDate"]?.asInt.map { Int32(clamping: $0) },
            usageLimit: spec["usageLimit"]?.asInt.map { Int32(clamping: $0) },
            requestNeeded: spec["requestNeeded"].flatMap { $0 == .null ? nil : $0.isTruthy }
        )
    }

    package static func link(_ invitation: ExportedInvitation) -> Value {
        guard case let .link(link, title, isPermanent, requestApproval, isRevoked, _, date, startDate, expireDate, usageLimit, count, requestedCount, pricing) = invitation else { return .null }
        return [
            "url": .string(link), "title": optionalString(title), "permanent": .bool(isPermanent), "revoked": .bool(isRevoked),
            "approval": .bool(requestApproval), "paid": .bool(pricing != nil),
            "price": pricing.map { .record(["stars": .int(Int($0.amount.value)), "nanos": .int(Int($0.amount.nanos))]) } ?? .null,
            "expires": optionalInt(expireDate), "start": .int(Int(startDate ?? date)),
            "limit": optionalInt(usageLimit), "joined": optionalInt(count), "requested": optionalInt(requestedCount),
        ]
    }

    package static func peerName(_ peer: EnginePeer, id: Int64, avatar: String?, fields: [String: Value] = [:]) -> Value {
        var result = fields
        result["id"] = .string(String(id))
        if let avatar { result["avatar"] = .string(avatar) }
        switch peer {
        case let .user(user):
            let details: [String: Value] = [
                "firstName": optionalString(user.firstName), "lastName": optionalString(user.lastName),
                "phone": optionalString(user.phone), "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ]
            if avatar != nil { result["user"] = .record(details) } else {
                result["user"] = true
                result.merge(details) { _, value in value }
            }
        case let .channel(channel): result["title"] = .string(channel.title)
        case let .legacyGroup(group): result["title"] = .string(group.title)
        case let .community(community): result["title"] = .string(community.title)
        case .secretChat: break
        }
        return .record(result)
    }

    package static func inviteLinks(
        state: LoomAppDataInviteLinkStore.State,
        chat: Peer,
        creator: Peer?,
        isAdmin: Bool,
        joined: [Peer],
        creators: [Creator],
        prefix: String,
        avatar: (Peer) -> String
    ) -> Value {
        let permanent = isAdmin || chat.addressName == nil ? state.list?.first(where: \.isPermanent) : nil
        var broadcast = false
        if let channel = chat as? TelegramChannel, case .broadcast = channel.info { broadcast = true }
        var bot = false
        if let user = creator as? TelegramUser { bot = user.botInfo != nil }
        return [
            "ready": true, "isAdmin": .bool(isAdmin), "isChannel": .bool(broadcast),
            "peer": peerName(EnginePeer(chat), id: chat.id.toInt64(), avatar: avatar(chat)),
            "admin": creator.map { peerName(EnginePeer($0), id: $0.id.toInt64(), avatar: avatar($0), fields: ["bot": .bool(bot)]) } ?? .null,
            "totalCount": .int(Int(state.totalCount)), "primary": permanent.map(link) ?? .null,
            "publicURL": isAdmin ? .null : chat.addressName.map { .string(prefix + $0) } ?? .null,
            "active": state.list.map { list in .list(list.filter { $0.link != permanent?.link }.map(link)) } ?? .null,
            "revoked": .list((state.revokedList ?? []).map(link)),
            "creators": .list(creators.map { peerName(EnginePeer($0.peer), id: $0.peer.id.toInt64(), avatar: avatar($0.peer), fields: ["count": .int(Int($0.count))]) }),
            "joined": .list(joined.map { .record(["key": .string(String($0.id.toInt64()))]) }),
            "canLoadMore": .bool(state.canLoadMore),
        ]
    }

    package static func inviteLinkDetails(
        url: String,
        invitation: ExportedInvitation,
        admin: Peer?,
        joined: Importers,
        requested: Importers,
        isVisible: (PeerId) -> Bool,
        avatar: (Peer) -> String
    ) -> (value: Value, native: [Peer]) {
        guard case let .link(_, title, isPermanent, requestApproval, isRevoked, _, date, _, expireDate, usageLimit, count, _, pricing) = invitation else {
            return (.null, [])
        }
        func visible(_ importers: Importers) -> [Importer] {
            importers.items.filter { isVisible($0.peer.id) }
        }
        func list(_ items: [Importer]) -> Value {
            .list(items.map { peerName(EnginePeer($0.peer), id: $0.peer.id.toInt64(), avatar: avatar($0.peer), fields: ["date": .int(Int($0.date)), "viaFolder": .bool($0.viaFolder)]) })
        }
        let joinedPeople = visible(joined), requestedPeople = visible(requested)
        var bot = false
        if let user = admin as? TelegramUser { bot = user.botInfo != nil }
        let value: Value = [
            "link": .string(url), "title": optionalString(title), "revoked": .bool(isRevoked), "permanent": .bool(isPermanent),
            "approval": .bool(requestApproval), "expiresAt": optionalInt(expireDate), "usageLimit": optionalInt(usageLimit),
            "usedCount": optionalInt(count),
            "pricing": pricing.map { .record(["stars": .int(Int($0.amount.value)), "nanos": .int(Int($0.amount.nanos))]) } ?? .null,
            "admin": admin.map { peerName(EnginePeer($0), id: $0.id.toInt64(), avatar: avatar($0), fields: ["date": .int(Int(date)), "bot": .bool(bot)]) } ?? .null,
            "joinedCount": .int(Int(joined.count)), "joined": list(joinedPeople), "moreJoined": .bool(joined.canLoadMore),
            "requestedCount": .int(Int(requested.count)), "requested": list(requestedPeople), "moreRequested": .bool(requested.canLoadMore),
        ]
        return (value, [admin].compactMap { $0 } + joinedPeople.map(\.peer) + requestedPeople.map(\.peer))
    }

    package static func storeKey(_ id: PeerId, adminId: PeerId?) -> String {
        "\(id.toInt64())|\(adminId?.toInt64() ?? 0)"
    }

    private static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
    private static func optionalInt<T: BinaryInteger>(_ value: T?) -> Value { value.map { .int(Int($0)) } ?? .null }
}
