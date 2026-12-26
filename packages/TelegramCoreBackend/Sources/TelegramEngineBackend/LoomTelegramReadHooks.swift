import PeerDisplayName
import Postbox
import TelegramCore

package enum LoomTelegramReadHooks {
    package static var peerDisplayTitle: (Peer) -> String = { PeerDisplayRule.named($0) }
    package static var peerDisplayLetters: (Peer) -> [String] = { $0.displayLetters }
}
extension Peer { var displayTitle: String { LoomTelegramReadHooks.peerDisplayTitle(self) } }
