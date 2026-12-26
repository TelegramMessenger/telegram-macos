import Foundation
import InputDataUI
import LoomCore
import LoomStore
import PlatformServices
import Postbox
import SwiftSignalKit

public final class LoomStorePostbox: LoomStoreBackend {
    static let collectionId: Int8 = -76

    private let postbox: Postbox

    init(postbox: Postbox) {
        self.postbox = postbox
    }

    private static let registryKey: ValueBoxKey = {
        let key = ValueBoxKey(length: 1)
        key.setInt8(0, value: 0)
        return key
    }()

    private static func entry(_ id: Data?) -> ItemCacheEntryId {
        guard let id else { return ItemCacheEntryId(collectionId: LoomStorePostbox.collectionId, key: registryKey) }
        let key = ValueBoxKey(length: 1 + id.count)
        key.setInt8(0, value: 1)
        if !id.isEmpty {
            key.setData(1, value: id)
        }
        return ItemCacheEntryId(collectionId: LoomStorePostbox.collectionId, key: key)
    }

    public func loadRegistry(_ done: @escaping (Data?) -> Void) {
        _ = postbox.transaction { transaction -> Data? in
            transaction.retrieveItemCacheEntry(id: LoomStorePostbox.entry(nil))?.data
        }.start(next: done)
    }

    public func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {
        _ = postbox.transaction { transaction -> [Data: Data] in
            var out: [Data: Data] = [:]
            for id in ids where id.count == LoomStoreNamespace.idLength {
                out[id] = transaction.retrieveItemCacheEntry(id: LoomStorePostbox.entry(id))?.data
            }
            return out
        }.start(next: done)
    }

    public func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {
        _ = postbox.transaction { transaction -> Void in
            for (id, blob) in blobs where id.count == LoomStoreNamespace.idLength {
                if let blob {
                    transaction.putItemCacheEntry(id: LoomStorePostbox.entry(id), entry: CodableEntry(data: blob))
                } else {
                    transaction.removeItemCacheEntry(id: LoomStorePostbox.entry(id))
                }
            }
            transaction.putItemCacheEntry(id: LoomStorePostbox.entry(nil), entry: CodableEntry(data: registry))
        }.start(completed: done)
    }

    private static var observers: [NSObjectProtocol] = []

    public static func makeStore(postbox: Postbox) -> LoomStore {
        let store = LoomStore(backend: LoomStorePostbox(postbox: postbox), isolatesPersistence: true)
        observers.append(NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { [weak store] _ in
            store?.flushAndWait(timeout: 1)
        })
        for name in [Platform.current.application.notification(.willResignActive), Platform.current.application.notification(.didHide)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak store] _ in
                store?.flushNow {}
            })
        }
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

private final class LoomStoreLibraryHolder {
    let libraries: LoomLibraries
    init(_ libraries: LoomLibraries) { self.libraries = libraries }
}
