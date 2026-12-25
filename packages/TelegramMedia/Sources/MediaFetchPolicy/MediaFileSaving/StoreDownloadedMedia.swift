import TelegramMediaImages; import TelegramMediaResources
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings

private final class DownloadedMediaStoreContext {
    private static var hasReportedFailure = false
    private let queue: Queue
    private var disposable: Disposable?
    
    init(queue: Queue) {
        self.queue = queue
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    func start(postbox: Postbox, storeSettings: Signal<AutomaticMediaDownloadSettings, NoError>, media: AnyMediaReference, completed: @escaping () -> Void) {
        var resource: TelegramMediaResource?
        if let image = media.media as? TelegramMediaImage {
            resource = largestImageRepresentation(image.representations)?.resource
        } else if let file = media.media as? TelegramMediaFile {
            resource = file.resource
        }
        if let resource = resource {
            self.disposable = (storeSettings
            |> take(1)
            |> mapToSignal { _ -> Signal<MediaResourceData, NoError> in
                return postbox.mediaBox.resourceData(resource)
            }
            |> deliverOn(queue)).start(next: { data in
                if !data.complete {
                    return
                }
                if let file = media.media as? TelegramMediaFile,
                   !file.isMusic && !file.isAnimated && !file.isVideo && !file.isVoice && !file.isInstantVideo && !file.isSticker {
                    _ = (copyToDownloads(file, postbox: postbox, automatic: true) |> deliverOnMainQueue).start(next: { path in
                        guard path == nil, !DownloadedMediaStoreContext.hasReportedFailure, lockdownFileRule(file, scope: .extended) != .never,
                              let window = MediaFileSavingHooks.installed?.activeWindow() else { return }
                        DownloadedMediaStoreContext.hasReportedFailure = true
                        explainUnsavedFile(file, for: window)
                    })
                }
                completed()
            })
        } else {
            completed()
        }
    }
}

private final class DownloadedMediaStoreManagerPrivateImpl {
    private let queue: Queue
    private let postbox: Postbox
    
    private var storeContexts: [MediaId: DownloadedMediaStoreContext] = [:]
    
    private let storeSettings = Promise<AutomaticMediaDownloadSettings>()
    
    init(queue: Queue, postbox: Postbox) {
        self.queue = queue
        self.postbox = postbox
        
        self.storeSettings.set(automaticDownloadSettings(postbox: postbox))
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }
    
    func store(_ media: AnyMediaReference) {
        guard let id = media.media.id else {
            return
        }
        
        if self.storeContexts[id] == nil {
            let context = DownloadedMediaStoreContext(queue: self.queue)
            self.storeContexts[id] = context
            context.start(postbox: self.postbox, storeSettings: self.storeSettings.get(), media: media, completed: { [weak self, weak context] in
                guard let strongSelf = self, let context = context else {
                    return
                }
                assert(strongSelf.queue.isCurrent())
                if strongSelf.storeContexts[id] === context {
                    strongSelf.storeContexts.removeValue(forKey: id)
                }
            })
        }
    }
}

public final class DownloadedMediaStoreManagerImpl: DownloadedMediaStoreManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<DownloadedMediaStoreManagerPrivateImpl>
    
    public init(postbox: Postbox, accountManager _: AccountManager<TelegramAccountManagerTypes>) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return DownloadedMediaStoreManagerPrivateImpl(queue: queue, postbox: postbox)
        })
    }
    
    public func store(_ media: AnyMediaReference) {
        self.impl.with { impl in
            impl.store(media)
        }
    }
}
