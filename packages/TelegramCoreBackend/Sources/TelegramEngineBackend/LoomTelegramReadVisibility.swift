import Postbox
import TelegramCore

public struct LoomTelegramReadVisibility {
    let hiddenPeerIds: Set<PeerId>, isPrivate: Bool
    private let isPeerVisible: (PeerId) -> Bool
    public init(hiddenPeerIds: Set<PeerId>, isPrivate: Bool, isVisible: @escaping (PeerId) -> Bool) {
        (self.hiddenPeerIds, self.isPrivate) = (hiddenPeerIds, isPrivate)
        self.isPeerVisible = isVisible
    }
    package func isVisible(_ peerId: PeerId) -> Bool { isPeerVisible(peerId) }
    func allowsActivity(from peerId: PeerId) -> Bool { !hiddenPeerIds.contains(peerId) || (isPrivate && isPeerVisible(peerId)) }
    func isVisible(_ message: Message) -> Bool { isVisible(message.id.peerId) }
    func isVisible(_ message: EngineMessage) -> Bool { isVisible(message.id.peerId) }
}
