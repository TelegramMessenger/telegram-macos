import InputDataUI
import LoomCore
import TelegramCore
import TelegramUtils

enum WebAppLoomPeer {
    static func model(_ peer: EnginePeer) -> Value {
        .record(LoomPeerRecord.name(peer._asPeer()) ?? ["fallbackTitle": .string(peer.displayTitle)])
    }
}
