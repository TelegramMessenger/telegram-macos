import PeerDisplayName
import Postbox
import TelegramCore

package struct LoomTelegramReadHooks {
    package let peerDisplayTitle: (Peer) -> String, peerDisplayLetters: (Peer) -> [String]
    package init(peerDisplayTitle: @escaping (Peer) -> String, peerDisplayLetters: @escaping (Peer) -> [String]) {
        (self.peerDisplayTitle, self.peerDisplayLetters) = (peerDisplayTitle, peerDisplayLetters)
    }

    package static private(set) var current = LoomTelegramReadHooks(peerDisplayTitle: { PeerDisplayRule.named($0) }, peerDisplayLetters: { $0.displayLetters })
    package static func install(_ hooks: LoomTelegramReadHooks) { current = hooks }
}
extension Peer { var displayTitle: String { LoomTelegramReadHooks.current.peerDisplayTitle(self) } }
