import ChatPermissions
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
            guard let self else { return }
            let postbox = self.postbox
            let data = postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> mapToSignal { _ in postbox.isCopyProtected(media) } |> deliverOn(self.queue)
            let download = MetaDisposable()
            self.waiting.updateValue(download, forKey: file.fileId)?.dispose()
            download.set(data.start(next: { [weak self] isCopyProtected in
                guard let self else { return }
                self.waiting[file.fileId] = nil
                guard !isCopyProtected else { return }
                _ = (copyToDownloads(file, postbox: postbox, automatic: true) |> deliverOnMainQueue).start(next: { path in
                    guard path == nil, !Self.hasReportedFailure, lockdownFileRule(file, scope: .extended) != .never else { return }
                    Self.hasReportedFailure = true
                    explainUnsavedFile(file, for: InputDataUIHooks.mainWindow())
                })
            }))
        }
    }
}
