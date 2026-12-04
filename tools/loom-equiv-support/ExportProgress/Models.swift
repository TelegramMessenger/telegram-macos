import Foundation
import LoomCore

public struct PeerEquatable: Equatable {
    public struct Peer: Equatable {
        public struct Id: Equatable {
            let value: Int64
            func toInt64() -> Int64 { value }
        }
        let id: Id
    }
    let peer: Peer

    public init(_ value: Int64) {
        peer = Peer(id: Peer.Id(value: value))
    }
}

public func chatProgressValue(_ update: ChatExportUpdate?, title: String, media: Bool, password: Bool) -> Value {
    ExportProgressLoomLibrary.chatState(update, peerTitle: title, downloadsMedia: media, password: password)
}

public func accountProgressValue(_ update: FullExportUpdate?, media: Bool, password: Bool) -> Value {
    ExportProgressLoomLibrary.fullState(update, downloadsMedia: media, password: password)
}

public func chatFailure(_ id: Int64, _ reason: String) -> FullExportChatFailure {
    FullExportChatFailure(peer: PeerEquatable(id), reason: reason)
}
