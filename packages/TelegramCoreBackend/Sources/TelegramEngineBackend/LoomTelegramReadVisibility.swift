import TelegramCore

public struct LoomTelegramReadVisibility {
    let hiddenPeerIds: Set<EnginePeer.Id>, isPrivate: Bool
    private let isPeerVisible: (EnginePeer.Id) -> Bool
    public init(hiddenPeerIds: Set<EnginePeer.Id>, isPrivate: Bool, isVisible: @escaping (EnginePeer.Id) -> Bool) {
        (self.hiddenPeerIds, self.isPrivate) = (hiddenPeerIds, isPrivate)
        self.isPeerVisible = isVisible
    }
    public func isVisible(_ peerId: EnginePeer.Id) -> Bool { isPeerVisible(peerId) }
    public func allowsActivity(from peerId: EnginePeer.Id) -> Bool { !hiddenPeerIds.contains(peerId) || (isPrivate && isPeerVisible(peerId)) }
    public func isVisible(_ message: EngineRawMessage) -> Bool { isVisible(message.id.peerId) }
    func isVisible(_ message: EngineMessage) -> Bool { isVisible(message.id.peerId) }
}
