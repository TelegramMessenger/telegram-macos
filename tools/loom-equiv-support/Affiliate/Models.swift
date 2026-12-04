public struct PeerId: Hashable {
    let value: Int64

    public init(_ value: Int64) {
        self.value = value
    }

    func toInt64() -> Int64 { value }
}

public class Peer: Equatable {
    let id: PeerId
    let displayTitle: String

    public init(_ id: Int64, _ title: String) {
        self.id = PeerId(id)
        self.displayTitle = title
    }

    public static func == (lhs: Peer, rhs: Peer) -> Bool {
        lhs.id == rhs.id && lhs.displayTitle == rhs.displayTitle
    }

    func _asPeer() -> Peer { self }
}

public final class TelegramUser: Peer {
    let subscriberCount: Int32?

    public init(_ id: Int64, _ title: String, subscribers: Int32?) {
        self.subscriberCount = subscribers
        super.init(id, title)
    }
}

public typealias EnginePeer = Peer

struct HiddenChatsVisibility {
    let hidden: Set<PeerId>

    func allowsActivity(from id: PeerId) -> Bool { !hidden.contains(id) }
}
