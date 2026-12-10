import Postbox
import TelegramCore

public struct LoomTelegramReadHooks {
    public let peerDisplayTitle: (Peer) -> String
    public let peerDisplayLetters: (Peer) -> [String]

    public init(peerDisplayTitle: @escaping (Peer) -> String, peerDisplayLetters: @escaping (Peer) -> [String]) {
        self.peerDisplayTitle = peerDisplayTitle
        self.peerDisplayLetters = peerDisplayLetters
    }

    static private(set) var current = LoomTelegramReadHooks(peerDisplayTitle: { $0.debugDisplayTitle }, peerDisplayLetters: { $0.displayLetters })

    public static func install(_ hooks: LoomTelegramReadHooks) {
        current = hooks
    }
}
