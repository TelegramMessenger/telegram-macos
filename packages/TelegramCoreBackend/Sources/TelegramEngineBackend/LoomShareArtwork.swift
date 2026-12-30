import Foundation
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

public enum LoomShareArtwork {
    private final class Preload {
        let work = DisposableSet()
        var gifts: ProfileGiftsContext?
        deinit { work.dispose() }
    }

    private static let preloads = LoomMediaCache<[EnginePeer.Id], Preload>(capacity: 2)
    private static let backdrops = MetaDisposable()
    private static var backdropOwner: EnginePeer.Id?

    private static func editable(_ peer: EnginePeer, _ owner: EnginePeer.Id) -> Bool {
        if peer.id == owner { return true }
        guard case let .channel(channel) = peer, !(channel.addressName ?? "").isEmpty else { return false }
        return channel.flags.contains(.isCreator) || channel.hasPermission(.changeInfo)
    }

    public static func preload(_ engine: TelegramEngine, peer: EnginePeer? = nil) {
        let owner = engine.account.peerId
        let canEdit = peer.map { editable($0, owner) } ?? true
        guard canEdit || !(peer?.addressName ?? "").isEmpty else { return }
        warm(engine, peer?.id ?? owner, canEdit)
    }

    private static func warm(_ engine: TelegramEngine, _ id: EnginePeer.Id, _ canEdit: Bool) {
        assert(Thread.isMainThread)
        let owner = engine.account.peerId, key = [owner, id]
        if !preloads.contains(key) {
            let entry = preloads.store(Preload(), for: key)
            entry.work.add((engine.peers.getShareTheme(peerId: id) |> take(1)).start())
            entry.work.add(engine.peers.preloadShareTheme(peerId: id).start())
            if canEdit { entry.gifts = gifts(engine, id) }
            Queue.mainQueue().after(60) { [weak entry] in
                if let entry { preloads.remove(key, if: { $0 === entry }) }
            }
        }
        if backdropOwner != owner {
            backdropOwner = owner
            backdrops.set(engine.peers.shareThemeBackdrops().start())
        }
    }

    public static func stickerData(_ engine: TelegramEngine, _ file: TelegramMediaFile) -> Signal<EngineMediaResource.ResourceData?, NoError> {
        let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
        return Signal { subscriber in
            let work = DisposableSet()
            work.add(engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .sticker).start())
            work.add((engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter(\.isComplete) |> take(1)).start(next: {
                subscriber.putNext($0)
                subscriber.putCompletion()
            }))
            return work
        }
    }

    public static func target(_ engine: TelegramEngine, _ id: EnginePeer.Id, _ privacy: Signal<AccountPrivacySettings?, NoError>) -> Signal<(EnginePeer, Bool, Bool)?, NoError> {
        let owner = engine.account.peerId
        warm(engine, id, id == owner)
        return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        |> mapToSignal { peer -> Signal<(EnginePeer, Bool, Bool)?, NoError> in
            guard let peer else { return .single(nil) }
            let access = editable(peer, owner)
            guard id == owner, (peer.addressName ?? "").isEmpty else { return .single((peer, false, access)) }
            return privacy |> filter { $0 != nil } |> take(1) |> timeout(3, queue: .mainQueue(), alternate: .single(nil)) |> map { (peer, $0?.phoneDiscoveryEnabled != true, access) }
        }
    }

    public static func takeGifts(_ engine: TelegramEngine, _ id: EnginePeer.Id) -> ProfileGiftsContext {
        preloads.remove([engine.account.peerId, id])?.gifts ?? gifts(engine, id)
    }

    private static func gifts(_ engine: TelegramEngine, _ id: EnginePeer.Id) -> ProfileGiftsContext {
        ProfileGiftsContext(account: engine.account, peerId: id, filter: [.unique, .displayed, .hidden])
    }
}
