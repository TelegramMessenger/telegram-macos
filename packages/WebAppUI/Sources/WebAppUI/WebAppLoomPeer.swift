import InputDataUI
import LoomCore
import Postbox
import TelegramUtils

enum WebAppLoomPeer {
    static func model(_ peer: Peer) -> Value {
        .record(LoomPeerRecord.name(peer) ?? ["fallbackTitle": .string(peer.displayTitle)])
    }
}
