import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientSampleInvites {
    private let account: Account
    private let avatars: ClientAvatars
    private var states: [String: LoomAppDataInviteLinkStore.State] = [:]
    private var promises: [String: ValuePromise<LoomAppDataInviteLinkStore.State>] = [:]
    private var creatorsByPeer: [PeerId: [LoomAppDataInviteRecords.Creator]] = [:]
    private var nextIndex = 1

    init(_ account: Account, avatars: ClientAvatars) {
        (self.account, self.avatars) = (account, avatars)
        seed()
    }

    private func seed() {
        let club = ClientSampleChannels.club.id
        let diary = ClientSampleChannels.diary.id
        let flyers = ClientSampleChannels.flyers
        let own = account.peerId
        let clubKey = LoomAppDataInviteRecords.storeKey(club, adminId: nil)
        let clubAdminKey = LoomAppDataInviteRecords.storeKey(club, adminId: flyers[0].id)
        let diaryKey = LoomAppDataInviteRecords.storeKey(diary, adminId: nil)
        let baseDate: Int32 = 1_700_000_000
        let clubPrimary = ClientSampleChannels.invitation("kite-club")
        let clubVip = ExportedInvitation.link(link: "https://t.me/+sample-club-vip", title: "Weekend Crew", isPermanent: false, requestApproval: false, isRevoked: false, adminId: own, date: baseDate + 120, startDate: nil, expireDate: nil, usageLimit: 10, count: 3, requestedCount: nil, pricing: nil)
        let clubOld = ExportedInvitation.link(link: "https://t.me/+sample-club-old", title: "Old Link", isPermanent: false, requestApproval: false, isRevoked: true, adminId: own, date: baseDate - 600, startDate: nil, expireDate: nil, usageLimit: nil, count: 1, requestedCount: nil, pricing: nil)
        states[clubKey] = LoomAppDataInviteLinkStore.State(list: [clubPrimary, clubVip], next: nil, creators: nil, totalCount: 2, activeLoaded: true, revokedList: [clubOld], nextRevoked: nil, totalRevokedCount: 1, revokedLoaded: true)
        let adminPrimary = ExportedInvitation.link(link: "https://t.me/+sample-flyer-0", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: flyers[0].id, date: baseDate, startDate: nil, expireDate: nil, usageLimit: nil, count: 2, requestedCount: nil, pricing: nil)
        let adminActive = ExportedInvitation.link(link: "https://t.me/+sample-flyer-1", title: "Field Guests", isPermanent: false, requestApproval: false, isRevoked: false, adminId: flyers[0].id, date: baseDate + 60, startDate: nil, expireDate: nil, usageLimit: nil, count: 1, requestedCount: nil, pricing: nil)
        states[clubAdminKey] = LoomAppDataInviteLinkStore.State(list: [adminPrimary, adminActive], next: nil, creators: nil, totalCount: 2, activeLoaded: true, revokedList: [], nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: true)
        creatorsByPeer[club] = [LoomAppDataInviteRecords.Creator(peer: flyers[0], count: 2)]
        let diaryPrimary = ExportedInvitation.link(link: "https://t.me/+sample-cloud-diary", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: own, date: baseDate, startDate: nil, expireDate: nil, usageLimit: nil, count: 4, requestedCount: nil, pricing: nil)
        let diaryFriends = ExportedInvitation.link(link: "https://t.me/+sample-diary-friends", title: "Friends", isPermanent: false, requestApproval: false, isRevoked: false, adminId: own, date: baseDate + 240, startDate: nil, expireDate: nil, usageLimit: nil, count: 1, requestedCount: nil, pricing: nil)
        states[diaryKey] = LoomAppDataInviteLinkStore.State(list: [diaryPrimary, diaryFriends], next: nil, creators: nil, totalCount: 2, activeLoaded: true, revokedList: [], nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: true)
    }

    private func state(_ id: PeerId, adminId: PeerId?) -> LoomAppDataInviteLinkStore.State {
        let key = LoomAppDataInviteRecords.storeKey(id, adminId: adminId)
        if let current = states[key] { return current }
        let empty = LoomAppDataInviteLinkStore.State(list: [], next: nil, creators: nil, totalCount: 0, activeLoaded: true, revokedList: [], nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: true)
        states[key] = empty
        return empty
    }

    private func promise(_ id: PeerId, adminId: PeerId?) -> ValuePromise<LoomAppDataInviteLinkStore.State> {
        let key = LoomAppDataInviteRecords.storeKey(id, adminId: adminId)
        if let existing = promises[key] { return existing }
        let made = ValuePromise(state(id, adminId: adminId), ignoreRepeated: false)
        promises[key] = made
        return made
    }

    private func update(_ id: PeerId, adminId: PeerId?, _ transform: (LoomAppDataInviteLinkStore.State) -> LoomAppDataInviteLinkStore.State) {
        let key = LoomAppDataInviteRecords.storeKey(id, adminId: adminId)
        let updated = transform(state(id, adminId: adminId))
        states[key] = updated
        promises[key]?.set(updated)
    }

    private func holding(_ id: PeerId, link: String) -> (adminId: PeerId?, invitation: ExportedInvitation)? {
        let prefix = "\(id.toInt64())|"
        for (key, state) in states where key.hasPrefix(prefix) {
            if let invitation = state.invitation(link) {
                let rawAdmin = Int64(key.dropFirst(prefix.count)) ?? 0
                return (rawAdmin == 0 ? nil : PeerId(rawAdmin), invitation)
            }
        }
        return nil
    }

    private func peer(_ id: PeerId) -> Signal<Peer?, NoError> {
        account.postbox.transaction { $0.getPeer(id) }
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        switch fields {
        case let .inviteLinks(id, adminId): return Int64(id).map { inviteLinks(PeerId($0), adminId: adminId.flatMap(Int64.init).map(PeerId.init)) }
        case let .inviteLinkDetails(id, link): return Int64(id).map { inviteLinkDetails(PeerId($0), link: link) }
        default: return nil
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        func change(_ id: String, _ update: (PeerId) -> Value?) -> Bool {
            if let answer = Int64(id).flatMap({ update(PeerId($0)) }) { call.reply(answer) } else { call.fail("failed") }
            return true
        }
        switch fields {
        case let .createInviteLink(id, spec): return change(id) { .string(create($0, LoomAppDataInviteRecords.createSpec(spec))) }
        case let .editInviteLink(id, link, spec): return change(id) { edit($0, link: link, LoomAppDataInviteRecords.editSpec(spec)) ? .bool(true) : nil }
        case let .revokeInviteLink(id, link) where !link.isEmpty: return change(id) { revoke($0, link: link) ? .null : nil }
        case let .deleteInviteLink(id, link): return change(id) { delete($0, link: link) ? .null : nil }
        case let .deleteRevokedInviteLinks(id, adminId): return change(id) { deleteAllRevoked($0, adminId: Int64(adminId).map(PeerId.init)) ? .null : nil }
        default: return false
        }
    }

    private func inviteLinks(_ id: PeerId, adminId: PeerId?) -> Signal<LoomAppDataUpdate, NoError> {
        let creator: Signal<Peer?, NoError> = adminId.map { peer($0) } ?? .single(nil)
        return combineLatest(promise(id, adminId: adminId).get(), peer(id), creator) |> map { [weak self, avatars] state, chat, creator in
            guard let self, let chat else { return LoomAppDataUpdate(.null) }
            let isAdmin = adminId != nil
            let creators = isAdmin ? [] : (self.creatorsByPeer[id] ?? [])
            let joined = Array(ClientSampleChannels.flyers.prefix(2))
            let value = LoomAppDataInviteRecords.inviteLinks(state: state, chat: chat, creator: creator, isAdmin: isAdmin, joined: joined, creators: creators, prefix: "https://t.me/", avatar: { avatars.name($0) })
            return LoomAppDataUpdate(value, native: joined + creators.map(\.peer))
        }
    }

    private func inviteLinkDetails(_ id: PeerId, link: String) -> Signal<LoomAppDataUpdate, NoError> {
        let prefix = "\(id.toInt64())|"
        let key = states.first { $0.key.hasPrefix(prefix) && $0.value.invitation(link) != nil }?.key
        guard let key else { return .single(LoomAppDataUpdate(.null)) }
        let rawAdmin = Int64(key.dropFirst(prefix.count)) ?? 0
        let adminId = rawAdmin == 0 ? nil : PeerId(rawAdmin)
        return promise(id, adminId: adminId).get() |> mapToSignal { [weak self, avatars] state in
            guard let self, let invitation = state.invitation(link), case let .link(_, _, _, requestApproval, _, creatorId, date, _, _, _, _, _, _) = invitation else {
                return .single(LoomAppDataUpdate(.null))
            }
            return self.peer(creatorId) |> map { admin in
                let joinedItems = [
                    LoomAppDataInviteRecords.Importer(peer: ClientSampleChannels.flyers[1], date: date + 30, viaFolder: false),
                    LoomAppDataInviteRecords.Importer(peer: ClientSampleChannels.flyers[2], date: date + 90, viaFolder: true),
                ]
                let requestedItems = requestApproval ? [
                    LoomAppDataInviteRecords.Importer(peer: ClientSampleChannels.flyers[3], date: date + 120, viaFolder: false),
                ] : []
                let joined = LoomAppDataInviteRecords.Importers(count: Int32(joinedItems.count), canLoadMore: false, items: joinedItems)
                let requested = LoomAppDataInviteRecords.Importers(count: Int32(requestedItems.count), canLoadMore: false, items: requestedItems)
                let projected = LoomAppDataInviteRecords.inviteLinkDetails(url: link, invitation: invitation, admin: admin, joined: joined, requested: requested, isVisible: { _ in true }, avatar: { avatars.name($0) })
                return LoomAppDataUpdate(projected.value, native: projected.native)
            }
        }
    }

    private func create(_ id: PeerId, _ spec: LoomAppDataInviteRecords.CreateSpec) -> String {
        let url = "https://t.me/+sample-link-\(nextIndex)"
        nextIndex += 1
        let now = Int32(Date().timeIntervalSince1970)
        let created = ExportedInvitation.link(link: url, title: spec.title, isPermanent: false, requestApproval: spec.requestNeeded, isRevoked: false, adminId: account.peerId, date: now, startDate: nil, expireDate: spec.expireDate, usageLimit: spec.usageLimit, count: 0, requestedCount: nil, pricing: spec.pricing)
        update(id, adminId: nil) { state in
            var next = state
            next.list = [created] + (next.list ?? [])
            next.totalCount += 1
            return next
        }
        return url
    }

    private func edit(_ id: PeerId, link: String, _ spec: LoomAppDataInviteRecords.EditSpec) -> Bool {
        guard let found = holding(id, link: link), case let .link(url, oldTitle, isPermanent, oldApproval, isRevoked, creatorId, date, startDate, oldExpire, oldLimit, count, requestedCount, pricing) = found.invitation else {
            return false
        }
        let title = spec.title.map { $0.isEmpty ? nil : $0 } ?? oldTitle
        let expireDate = spec.expireDate.map { $0 == 0 ? nil : $0 } ?? oldExpire
        let usageLimit = spec.usageLimit.map { $0 == 0 ? nil : $0 } ?? oldLimit
        let requestApproval = spec.requestNeeded ?? oldApproval
        let edited = ExportedInvitation.link(link: url, title: title, isPermanent: isPermanent, requestApproval: requestApproval, isRevoked: isRevoked, adminId: creatorId, date: date, startDate: startDate, expireDate: expireDate, usageLimit: usageLimit, count: count, requestedCount: requestedCount, pricing: pricing)
        update(id, adminId: found.adminId) { state in
            var next = state
            if let index = next.list?.firstIndex(where: { $0.link == link }) { next.list?[index] = edited }
            return next
        }
        return true
    }

    private func revoke(_ id: PeerId, link: String) -> Bool {
        guard let found = holding(id, link: link), case let .link(_, _, isPermanent, _, _, creatorId, date, _, _, _, _, _, _) = found.invitation else {
            return false
        }
        update(id, adminId: found.adminId) { state in
            if isPermanent {
                let replacement = ExportedInvitation.link(link: "https://t.me/+sample-replaced-\(nextIndex)", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: creatorId, date: date + 1, startDate: nil, expireDate: nil, usageLimit: nil, count: 0, requestedCount: nil, pricing: nil)
                nextIndex += 1
                return LoomAppDataInviteLinkStore.applyingReplace(found.invitation, with: replacement, to: state)
            }
            return LoomAppDataInviteLinkStore.applyingUpdate(LoomAppDataInviteLinkStore.revoked(found.invitation), to: state)
        }
        return true
    }

    private func delete(_ id: PeerId, link: String) -> Bool {
        guard let found = holding(id, link: link), found.invitation.isRevoked else { return false }
        update(id, adminId: found.adminId) { state in
            var next = state
            next.revokedList?.removeAll { $0.link == link }
            next.totalRevokedCount -= 1
            return next
        }
        return true
    }

    private func deleteAllRevoked(_ id: PeerId, adminId: PeerId?) -> Bool {
        guard state(id, adminId: adminId).revokedList?.isEmpty == false else { return false }
        update(id, adminId: adminId) { state in
            var next = state
            next.revokedList?.removeAll()
            next.totalRevokedCount = 0
            next.nextRevoked = nil
            next.revokedLoaded = true
            return next
        }
        return true
    }
}
