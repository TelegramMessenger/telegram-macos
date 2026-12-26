import TelegramMediaImages; import TelegramMediaResources
import SwiftSignalKit
import TelegramCore
import Postbox
import InputDataUI

public final class DownloadedMediaStoreManagerImpl: DownloadedMediaStoreManager {
    private static var hasReportedFailure = false
    private let queue = Queue()
    private let postbox: Postbox
    private var waiting: [MediaId: Disposable] = [:]

    public init(postbox: Postbox) {
        self.postbox = postbox
    }

    deinit {
        waiting.values.forEach { $0.dispose() }
    }

    public func store(_ media: AnyMediaReference) {
        guard let file = media.media as? TelegramMediaFile,
              !file.isMusic && !file.isAnimated && !file.isVideo && !file.isVoice && !file.isInstantVideo && !file.isSticker else { return }
        queue.async { [weak self] in
            guard let self, self.waiting[file.fileId] == nil else { return }
            let data = self.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(self.queue)
            let download = MetaDisposable()
            self.waiting[file.fileId] = download
            download.set(data.start(next: { [weak self] _ in
                guard let self else { return }
                self.waiting[file.fileId] = nil
                _ = (copyToDownloads(file, postbox: self.postbox, automatic: true) |> deliverOnMainQueue).start(next: { path in
                    guard path == nil, !Self.hasReportedFailure, lockdownFileRule(file, scope: .extended) != .never else { return }
                    Self.hasReportedFailure = true
                    explainUnsavedFile(file, for: InputDataUIHooks.shared.mainWindow())
                })
            }))
        }
    }
}
