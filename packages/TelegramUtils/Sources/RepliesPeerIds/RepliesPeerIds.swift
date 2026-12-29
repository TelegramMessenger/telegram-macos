import TelegramCore

public enum RepliesPeerIds {
    public static let production: EnginePeer.Id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1271266957))
    public static let testing: EnginePeer.Id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(708513))
    public static let verificationCodes: EnginePeer.Id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(489000))
    public static var current: EnginePeer.Id = production
}
