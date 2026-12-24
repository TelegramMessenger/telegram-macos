import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientSampleJoining: ClientJoining {
    private static let known = ["sample-kite-club": ClientSampleChannels.club.id, "sample-cloud-diary": ClientSampleChannels.diary.id]
    private static let design = "sample-design-chat"
    static let invites = [
        design: invite("Design Chat", 10, people: ClientSample.people.prefix(4).map(\.peer)),
        "sample-loom-news": invite("Loom News", 1240, about: "News about the Loom engine and its tools.", photo: ClientSampleChannels.photo, asks: true, facts: ["channel", "broadcast", "verified"]),
        "sample-free-gifts": invite("Free Gifts", 86, asks: true, facts: ["scam"]),
    ]

    private let postbox: Postbox

    init(_ postbox: Postbox) { self.postbox = postbox }

    private static func invite(_ title: String, _ count: Int, about: String? = nil, photo: TelegramMediaImageRepresentation? = nil, people: [TelegramUser] = [], asks: Bool = false, facts: Set<String> = []) -> ClientInvite {
        let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0)), title: title, photo: [photo].compactMap { $0 }, participantCount: count, role: .member,
                                  membership: .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let avatar = Value.string(LoomPeerAvatars.name(group.id)), colors = theme.colors.peerColors(5)
        let members = people.map { user -> Value in
            var fields = LoomPeerRecord.user(user)
            fields["kind"] = "user"
            fields["avatar"] = .string(LoomPeerAvatars.name(user.id))
            return .record(fields)
        }
        var state: [String: Value] = ["avatar": avatar, "name": .string(title), "about": .optionalString(about), "participants": .int(count)]
        for fact in ["channel", "broadcast", "scam", "fake", "verified"] { state[fact] = .bool(facts.contains(fact)) }
        state["preview"] = ["avatar": avatar, "title": .string(title), "count": .int(count), "participants": people.isEmpty ? .null : .list(members), "avatarColors": [.string(colors.top.loomSRGBHex), .string(colors.bottom.loomSRGBHex)]]
        return ClientInvite(state: state, people: [group] + people, asks: asks)
    }

    func invitation(_ hash: String) -> Signal<ClientInvitation, JoinLinkInfoError> {
        postbox.transaction { transaction in
            if let id = Self.known[hash] ?? (hash == Self.design ? transaction.getPeer(ClientSampleChannels.chat.id)?.id : nil) { return .chat(id) }
            return Self.invites[hash].map(ClientInvitation.sheet) ?? .expired
        } |> castError(JoinLinkInfoError.self)
    }

    func join(_ hash: String, _ call: LoomCall) {
        let answer: Signal<Value, NoError> = hash == Self.design ? postbox.transaction { ["status": "joined", "peer": .peerKey(ClientSampleChannels.enter($0))] } : .single(["status": "requestSent"])
        call.waiveTimeout()
        call.onCancel((Signal<Void, NoError>.single(()) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { answer } |> deliverOnMainQueue).start(next: { call.reply($0) }).dispose)
    }
}
