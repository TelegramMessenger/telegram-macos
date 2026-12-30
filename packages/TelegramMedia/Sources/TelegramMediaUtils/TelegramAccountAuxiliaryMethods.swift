import Foundation
import ImageDecodeXPC
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
import TelegramMediaResources

public func prepareAccountMedia() {
    registerTelegramMediaResources()
    TelegramEngine.setEncryptsNewMediaByDefault(true)
    Queue.concurrentBackgroundQueue().async { removeAbandonedCopies(in: .shared) }
}

func removeAbandonedCopies(in store: EngineMediaBoxPlaintextLeaseStore) {
    guard Platform.current.regularFiles.isOwnedDirectory(store.rootPath) else { return }
    store.removeAbandonedProcessDirectories()
}

private let mediaAccounts = Atomic<[ObjectIdentifier: () -> Account?]>(value: [:])

public let telegramAccountAuxiliaryMethods = AccountAuxiliaryMethods(fetchResource: { postbox, resource, range, tag in
    switch resource {
    case let resource as LocalFileGifMediaResource: return fetchGifMediaResource(resource: resource)
    case let resource as LocalFileArchiveMediaResource:
        let account = mediaAccounts.with { $0[ObjectIdentifier(postbox)] }
        return fetchArchiveMediaResource(resource: resource) {
            if let account = account?() { resource.finishStorage(in: TelegramEngine(account: account)) }
        }
    case let resource as LocalFileVideoMediaResource: return fetchMovMediaResource(resource: resource)
    case let resource as LottieSoundMediaResource: return fetchLottieSoundData(resource: resource)
    case is LocalFileMediaResource: return .fail(.generic)
    default: return nil
    }
}, fetchResourceMediaReferenceHash: { resource in
    return .single(nil) |> runOn(Queue.concurrentDefaultQueue())
}, prepareSecretThumbnailData: { resource in
    return nil
}, backgroundUpload: { _, _, _ in
    return .single(nil)
})

public func setupMedia(_ account: Account) {
    _ = mediaAccounts.modify {
        var live = $0.filter { $0.value() != nil }
        live[ObjectIdentifier(account.postbox)] = { [weak account] in account }
        return live
    }
    setupAccount(account, fetchCachedResourceRepresentation: fetchCachedResourceRepresentation, transformOutgoingMessageMedia: { [weak account] _, _, ref, opp in
        account.map { transformOutgoingMessageMedia(engine: TelegramEngine(account: $0), reference: ref, opportunistic: opp) } ?? .single(nil)
    })
}

private func fetchGifMediaResource(resource: LocalFileGifMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    return Signal { subscriber in
        subscriber.putNext(.reset)
        let queue: Queue = Queue()
        let cancelled = Atomic(value: false)
        let exportPath = temporaryMediaFolder + "\(resource.randomId).mp4"
        queue.async {
            guard !cancelled.with({ $0 }) else { return }
            guard let data = isolatedImageData(contentsOf: URL(fileURLWithPath: resource.path)) else {
                if !cancelled.with({ $0 }) { subscriber.putError(.generic) }
                return
            }
            IsolatedGifConverter.convert(data, exportPath: exportPath, completion: { path in
                if cancelled.with({ $0 }) {
                    try? FileManager.default.removeItem(atPath: path)
                    return
                }
                subscriber.putNext(.moveLocalFile(path: path))
                subscriber.putCompletion()
            }, failure: {
                if !cancelled.with({ $0 }) { subscriber.putError(.generic) }
            }, isCancelled: {
                return cancelled.with({ $0 })
            })
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
        }
    }
}
