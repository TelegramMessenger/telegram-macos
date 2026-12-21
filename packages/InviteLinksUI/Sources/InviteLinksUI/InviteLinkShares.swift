import Postbox
import TelegramCore

public enum InviteLinkShares {
    private final class Entry {
        weak var requests: PeerInvitationImportersContext?
        init(_ requests: PeerInvitationImportersContext) { self.requests = requests }
    }

    private static var entries: [String: Entry] = [:]

    private static func key(_ account: AccountRecordId, _ peerId: PeerId) -> String {
        "\(account.int64)|\(peerId.toInt64())"
    }

    static func share(_ requests: PeerInvitationImportersContext, account: AccountRecordId, peerId: PeerId) {
        entries = entries.filter { $0.value.requests != nil }
        entries[key(account, peerId)] = Entry(requests)
    }

    public static func joinRequests(account: AccountRecordId, peerId: PeerId) -> PeerInvitationImportersContext? {
        entries[key(account, peerId)]?.requests
    }
}
