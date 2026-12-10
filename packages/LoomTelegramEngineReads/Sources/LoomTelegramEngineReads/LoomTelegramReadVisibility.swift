import Postbox
import TelegramCore

public struct LoomTelegramReadVisibility {
    let hiddenPeerIds: Set<PeerId>
    let isPrivate: Bool
    private let isPeerVisible: (PeerId) -> Bool

    public init(hiddenPeerIds: Set<PeerId>, isPrivate: Bool, isVisible: @escaping (PeerId) -> Bool) {
        self.hiddenPeerIds = hiddenPeerIds
        self.isPrivate = isPrivate
        self.isPeerVisible = isVisible
    }

    func isVisible(_ peerId: PeerId) -> Bool {
        isPeerVisible(peerId)
    }

    func isVisible(_ message: Message) -> Bool {
        isVisible(message.id.peerId)
    }

    func isVisible(_ message: EngineMessage) -> Bool {
        isVisible(message.id.peerId)
    }
}
