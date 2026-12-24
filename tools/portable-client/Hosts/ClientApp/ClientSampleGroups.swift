import ClientUploads
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleGroups: ClientGroups {
    private let postbox: Postbox
    private let own: PeerId
    private let refusing = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(6))
    private var last: Int64 = 100

    init(_ postbox: Postbox, own: PeerId) { (self.postbox, self.own) = (postbox, own) }

    func create(_ title: String, _ people: [PeerId], timer: Int32) -> Signal<CreateGroupResult?, CreateGroupError> {
        guard people != [refusing] else { return .fail(.privacy) |> delay(0.3, queue: .mainQueue()) }
        last += 1
        let now = Int32(Date().timeIntervalSince1970), id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(last))
        let members: [GroupParticipant] = [.creator(id: own, rank: nil)] + people.filter { $0 != refusing }.map { .member(id: $0, invitedBy: own, invitedAt: now, rank: nil) }
        let group = TelegramGroup(id: id, title: title, photo: [], participantCount: members.count, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: now, version: 1)
        let work = postbox.transaction { [own, refusing] transaction -> CreateGroupResult? in
            transaction.updatePeersInternal([group]) { $1 }
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in
                CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: members, version: 1)).withUpdatedAutoremoveTimeout(.known(timer == 0 ? nil : CachedPeerAutoremoveTimeout.Value(peerValue: timer)))
            }
            ClientSample.keep([ClientSample.call(MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 1), from: own, incoming: false, at: now, .groupCreated(title: title))], in: id, last: 1, transaction)
            let forbidden = people.filter { $0 == refusing }.compactMap(transaction.getPeer).map { TelegramForbiddenInvitePeer(peer: EnginePeer($0), canInviteWithPremium: false, premiumRequiredToContact: false) }
            return CreateGroupResult(peerId: id, result: TelegramInvitePeersResult(forbiddenPeers: forbidden))
        }
        return work |> castError(CreateGroupError.self) |> delay(0.3, queue: .mainQueue())
    }

    func setPhoto(_ photo: Attachment, of group: PeerId) -> Signal<Never, UploadPeerPhotoError> {
        let picture = photo.photo.map { TelegramMediaImageRepresentation(dimensions: $0, resource: photo.resource, progressiveSizes: [], immediateThumbnailData: nil) }
        return postbox.transaction { transaction in
            guard let old = transaction.getPeer(group) as? TelegramGroup, let picture else { return }
            transaction.updatePeersInternal([TelegramGroup(id: old.id, title: old.title, photo: [picture], participantCount: old.participantCount, role: old.role, membership: old.membership, flags: old.flags,
                                                           defaultBannedRights: old.defaultBannedRights, migrationReference: old.migrationReference, creationDate: old.creationDate, version: old.version + 1)]) { $1 }
        } |> castError(UploadPeerPhotoError.self) |> ignoreValues
    }
}
