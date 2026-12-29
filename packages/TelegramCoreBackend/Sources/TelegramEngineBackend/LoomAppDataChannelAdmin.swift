import Foundation
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    static func ownershipTransferErrorCode(_ error: ChatOwnershipTransferError) -> String {
        switch error {
        case .generic: "generic"
        case .tooMuchJoined: "tooMuchJoined"
        case .authSessionTooFresh: "authSessionTooFresh"
        case .twoStepAuthMissing: "twoStepAuthMissing"
        case .twoStepAuthTooFresh: "twoStepAuthTooFresh"
        case .invalidPassword: "invalidPassword"
        case .requestPassword: "requestPassword"
        case .restricted: "restricted"
        case .userBlocked: "userBlocked"
        case .adminsTooMuch: "adminsTooMuch"
        case .userPublicChannelsTooMuch: "userPublicChannelsTooMuch"
        case .limitExceeded: "limitExceeded"
        case .userLocatedGroupsTooMuch: "userLocatedGroupsTooMuch"
        }
    }

    public func communityAdmin(_ id: EnginePeer.Id, member: EnginePeer.Id, wasAdmin: Bool) -> Signal<ChannelParticipantAdminInfo?, UpdateChannelAdminRightsError> {
        engine.data.get(EngineItem.Peer.Peer(id: id)) |> castError(UpdateChannelAdminRightsError.self) |> mapToSignal { [engine] peer in
            guard case .community? = peer else { return .fail(.generic) }
            return engine.peers.fetchChannelParticipant(peerId: id, participantId: member) |> castError(UpdateChannelAdminRightsError.self) |> mapToSignal { participant in
                guard case let .member(found, _, current, _, _, _)? = participant else { return participant == nil && !wasAdmin ? .single(nil) : .fail(.generic) }
                return found == member && wasAdmin == (current != nil) ? .single(current) : .fail(.generic)
            }
        }
    }

    func channelAdminInfo(_ peerId: EnginePeer.Id, adminId: EnginePeer.Id) -> AppDataSignal {
        let accountPeerId = engine.account.peerId
        let cached = engine.data.get(EngineItem.Peer.CachedData(id: peerId))
        let peers = engine.data.subscribe(EngineItem.Peer.Peer(id: peerId), EngineItem.Peer.Peer(id: adminId))
        return combineLatest(cached, peers) |> deliverOnMainQueue |> map { cached, peers in
            let chat = peers.0?._asPeer(), admin = peers.1?._asPeer(), guardBot = (cached as? CachedChannelData)?.guardBotId == adminId
            var kind = "", creator = false, canAddAdmins = false, inviteRestricted = false
            var mine: Value = .null, mask: TelegramChatAdminRightsFlags = []
            if let channel = chat as? TelegramChannel {
                switch channel.info {
                case .broadcast: kind = "broadcast"
                case .group: kind = channel.flags.contains(.isForum) ? "forum" : "supergroup"
                }
                creator = channel.flags.contains(.isCreator)
                canAddAdmins = channel.hasPermission(.addAdmins)
                mine = AdminRight.value(of: channel.adminRights?.rights)
                mask = .peerSpecific(peer: .channel(channel))
                inviteRestricted = channel.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
            } else if let group = chat as? TelegramGroup {
                kind = "group"
                if case .creator = group.role { creator = true }
                mask = .internal_groupSpecific
                inviteRestricted = group.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
            }
            let user = admin as? TelegramUser
            let isDeleted = user.map { $0.firstName == nil && $0.lastName == nil } ?? false
            let value: Value = .record([
                "ready": true, "kind": .string(kind), "creator": .bool(creator), "canAddAdmins": .bool(canAddAdmins),
                "mine": mine, "mask": AdminRight.value(of: mask),
                "groupMask": AdminRight.value(of: .internal_groupSpecific), "inviteRestricted": .bool(inviteRestricted),
                "title": .string(chat.map { PeerDisplayRule.named($0) } ?? ""), "guardBot": .bool(guardBot),
                "admin": .record([
                    "id": admin.map { .peerKey($0.id) } ?? "", "title": .string(admin.map { PeerDisplayRule.named($0) } ?? ""),
                    "bot": .bool(user?.botInfo != nil), "guardBot": .bool(user?.botInfo?.flags.contains(.isGuardBot) == true),
                    "deleted": .bool(isDeleted), "me": .bool(admin?.id == accountPeerId),
                ]),
            ])
            return LoomAppDataUpdate(value, native: admin.map { [$0] })
        }
    }

    func transferChannel(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard case .channelAdminTransfer(let inputPeerId, let inputAdminId, let event, let title, let desc, let inputErrors) = requestAction.fields, let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
        var errors: [String: String] = [:]
        for (k, v) in inputErrors { errors[k] = v.text }
        hooks.requestPassword(title, desc, call) { [weak context = hooks.context] password in
            (context?.peerChannelMemberCategoriesContextsManager.transferOwnership(peerId: id, memberId: adminId, password: password) ?? .fail(.generic)) |> deliverOnMainQueue |> ignoreValues |> `catch` { error -> Signal<Never, LoomPasswordCheckError> in
                if case .invalidPassword = error { return .fail(.wrong) }
                if let text = errors[Self.ownershipTransferErrorCode(error)], !text.isEmpty { return .fail(.custom(text)) }
                return .fail(.generic)
            } |> afterCompleted { if !event.isEmpty { call.send(event, []) } }
        }
    }
}
