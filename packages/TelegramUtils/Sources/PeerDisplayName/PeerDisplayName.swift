import TelegramCore

public enum PeerDisplayRule {
    public static func title(_ peer: EngineRawPeer) -> String { title(peer, other: { _ in nil }) }

    public static func title(_ peer: EngineRawPeer, other: (EngineRawPeer) -> String?) -> String {
        resolved(peer, other: other, phone: true) ?? " "
    }

    public static func named(_ peer: EngineRawPeer, phone: Bool = true) -> String {
        resolved(peer, other: { _ in nil }, phone: phone) ?? ""
    }

    private static func resolved(_ peer: EngineRawPeer, other: (EngineRawPeer) -> String?, phone: Bool) -> String? {
        if let user = peer as? TelegramUser {
            if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
            if user.firstName == nil && user.lastName == nil { return L.peer.deletedUser }
            let name = user.joinedDisplayName
            if !name.isEmpty { return name }
            if phone, let number = user.phone, !number.isEmpty { return number }
            return nil
        }
        let title = rawNonUserTitle(peer)
        return title.isEmpty ? other(peer) : title
    }

    public static func raw(_ peer: EngineRawPeer) -> String {
        (peer as? TelegramUser)?.joinedDisplayName ?? rawNonUserTitle(peer)
    }

    public static func compact(_ peer: EngineRawPeer) -> String { compact(peer, other: { _ in nil }) }

    public static func compact(_ peer: EngineRawPeer, other: (EngineRawPeer) -> String?) -> String {
        guard let user = peer as? TelegramUser else { return title(peer, other: other) }
        if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
        if let firstName = user.firstName, !firstName.isEmpty { return firstName }
        if let lastName = user.lastName, !lastName.isEmpty { return lastName }
        if let phone = user.phone, !phone.isEmpty { return phone }
        return (user.firstName == nil && user.lastName == nil) ? L.peer.deletedUser : " "
    }

    private static func rawNonUserTitle(_ peer: EngineRawPeer) -> String {
        switch peer {
        case let group as TelegramGroup: return group.title
        case let channel as TelegramChannel: return channel.title
        case let community as TelegramCommunity: return community.title
        default: return ""
        }
    }
}

private extension TelegramUser {
    var joinedDisplayName: String {
        [firstName, lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
