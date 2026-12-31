import Foundation
import InputDataUI
import LoomApp
import LoomStore
import PlatformServices
import SwiftSignalKit
import TelegramCore

public final class LoomStorePostbox: LoomStoreBackend {
    static let collectionId: Int8 = -76

    private let itemCache: TelegramEngine.ItemCache

    init(itemCache: TelegramEngine.ItemCache) {
        self.itemCache = itemCache
    }

    private static let registryKey: EngineDataBuffer = {
        let key = EngineDataBuffer(length: 1)
        key.setInt8(0, value: 0)
        return key
    }()

    private static func entry(_ id: Data?) -> EngineItemCacheEntryId {
        guard let id else { return EngineItemCacheEntryId(collectionId: LoomStorePostbox.collectionId, key: registryKey) }
        let key = EngineDataBuffer(length: 1 + id.count)
        key.setInt8(0, value: 1)
        if !id.isEmpty {
            key.setData(1, value: id)
        }
        return EngineItemCacheEntryId(collectionId: LoomStorePostbox.collectionId, key: key)
    }

    public func loadRegistry(_ done: @escaping (Data?) -> Void) {
        let key = LoomStorePostbox.entry(nil)
        _ = itemCache.entries(ids: [key]).start(next: { done($0[key]?.data) })
    }

    public func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {
        let pairs = ids.compactMap { $0.count == LoomStoreNamespace.idLength ? ($0, LoomStorePostbox.entry($0)) : nil }
        _ = itemCache.entries(ids: pairs.map(\.1)).start(next: { entries in
            var out: [Data: Data] = [:]
            for (id, key) in pairs {
                out[id] = entries[key]?.data
            }
            done(out)
        })
    }

    public func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {
        var entries: [(EngineItemCacheEntryId, EngineCodableEntry?)] = []
        for (id, blob) in blobs where id.count == LoomStoreNamespace.idLength {
            entries.append((LoomStorePostbox.entry(id), blob.map { EngineCodableEntry(data: $0) }))
        }
        entries.append((LoomStorePostbox.entry(nil), EngineCodableEntry(data: registry)))
        _ = itemCache.setEntries(entries).start(completed: done)
    }

    private static var observers: [PlatformObservation] = []

    public static func makeStore(itemCache: TelegramEngine.ItemCache) -> LoomStore {
        let store = LoomStore(backend: LoomStorePostbox(itemCache: itemCache), isolatesPersistence: true)
        let note = Platform.current.application.notification
        observers.append(NotificationCenter.default.observe([note(.willTerminate)]) { [weak store] in store?.flushAndWait(timeout: 1) })
        observers.append(NotificationCenter.default.observe([note(.willResignActive), note(.didHide)]) { [weak store] in store?.flushNow {} })
        return store
    }
}

public func installLoomStoreHooks() {
    LoomScreenController.storeLibraries = { controller in
        guard let id = controller.screenId, let context = controller.account as? any AppAccountContext, controller.document.meta["sensitive"]?.isTruthy != true else { return nil }
        let namespace: LoomStoreNamespace
        switch controller.origin {
        case .override: namespace = .override(screen: id, signer: "local")
        case .skin: return nil
        case .bundled, .rejectedOverride, .userPrelude, .userPreludeFallback: namespace = .app(screen: id)
        }
        let store = context.loomStore
        store.prepare(namespace)
        return controller.hostObject("loom.store.\(namespace.kind.rawValue)") { LoomStoreLibraryHolder(LoomStoreLibrary.make(store.session(namespace))) }.libraries
    }
}

private final class LoomStoreLibraryHolder<Libraries> {
    let libraries: Libraries
    init(_ libraries: Libraries) { self.libraries = libraries }
}
