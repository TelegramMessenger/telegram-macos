import Postbox; import TelegramCore; import TelegramUtils

struct LoomTelegramReadHooks {
    let peerDisplayTitle: (Peer) -> String, peerDisplayLetters: (Peer) -> [String]
    init(peerDisplayTitle: @escaping (Peer) -> String, peerDisplayLetters: @escaping (Peer) -> [String]) {
        (self.peerDisplayTitle, self.peerDisplayLetters) = (peerDisplayTitle, peerDisplayLetters)
    }

    static private(set) var current = LoomTelegramReadHooks(peerDisplayTitle: { $0.displayTitle }, peerDisplayLetters: TelegramUtils.peerDisplayLetters)
    static func install(_ hooks: LoomTelegramReadHooks) { current = hooks }
}
