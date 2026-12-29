import PeerDisplayName
import TelegramCore

public enum LoomTelegramReadHooks {
    public static var peerDisplayTitle: (EngineRawPeer) -> String = { PeerDisplayRule.named($0) }
    package static var peerDisplayLetters: (EngineRawPeer) -> [String] = { $0.displayLetters }
}
extension EngineRawPeer { var displayTitle: String { LoomTelegramReadHooks.peerDisplayTitle(self) } }
