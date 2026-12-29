import ChatPermissions
import TelegramMediaImages; import TelegramMediaResources
import SwiftSignalKit
import TelegramCore
import InputDataUI

public final class DownloadedMediaStoreManagerImpl: DownloadedMediaStoreManager {
    private static var hasReportedFailure = false
    private let queue = Queue()
    private let engine: TelegramEngine
    private var waiting: [EngineMedia.Id: Disposable] = [:]

    public init(engine: TelegramEngine) {
        self.engine = engine
    }

    deinit {
        waiting.values.forEach { $0.dispose() }
    }

    public func store(_ media: AnyMediaReference) {
        guard let file = media.media as? TelegramMediaFile,
              !file.isMusic && !file.isAnimated && !file.isVideo && !file.isVoice && !file.isInstantVideo && !file.isSticker else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let engine = self.engine
            let data = engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter { $0.isComplete } |> take(1) |> mapToSignal { _ in engine.account.postbox.isCopyProtected(media) } |> deliverOn(self.queue)
            let download = MetaDisposable()
            self.waiting.updateValue(download, forKey: file.fileId)?.dispose()
            download.set(data.start(next: { [weak self] isCopyProtected in
                guard let self else { return }
                self.waiting[file.fileId] = nil
                guard !isCopyProtected else { return }
                _ = (copyToDownloads(file, engine: engine, automatic: true) |> deliverOnMainQueue).start(next: { path in
                    guard path == nil, !Self.hasReportedFailure, lockdownFileRule(file, scope: .extended) != .never else { return }
                    Self.hasReportedFailure = true
                    explainUnsavedFile(file, for: InputDataUIHooks.mainWindow())
                })
            }))
        }
    }
}
