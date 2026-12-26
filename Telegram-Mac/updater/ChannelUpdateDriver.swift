import ChatCore; import AppWiring
import PlatformServices
#if !APP_STORE
import Foundation
import Sparkle
import SwiftSignalKit
import TelegramCore

#if HARNESS
private let updatesChannelFeed = "lkqweflkqwe"
#elseif STABLE
private let updatesChannelFeed = "macos_stable_updates_xml"
#else
private let updatesChannelFeed = "macos_beta_updates_xml"
#endif

final class InternalUpdateDriver: ExternalUpdateDriver {
    private final class OwnedArchive: NSObject {
        let url: URL

        init(path: String) {
            url = URL(fileURLWithPath: path)
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(removeExport), name: Platform.current.application.notification(.willTerminate), object: nil)
        }

        @objc private func removeExport() {
            try? FileManager.default.removeItem(at: url)
            let directory = url.deletingLastPathComponent()
            if directory.lastPathComponent.hasPrefix("tg-update-") {
                try? FileManager.default.removeItem(at: directory)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            removeExport()
        }
    }

    private let context: AccountContext
    private let feedDisposable = MetaDisposable()
    private let archiveDisposable = MetaDisposable()
    private var archiveGeneration = UUID()

    init(context: AccountContext) {
        self.context = context
        super.init()
    }

    deinit {
        feedDisposable.dispose()
        archiveDisposable.dispose()
    }

    override func checkForUpdates(at url: URL, host: UpdateHost, domain: String?) {
        guard let generation = prepareFeed(at: url, host: host, domain: nil) else {
            return
        }
        let signal = requestUpdatesXml(account: context.account, source: updatesChannelFeed) |> deliverOnMainQueue |> timeout(20.0, queue: .mainQueue(), alternate: .fail(.xmlLoad))
        feedDisposable.set(signal.start(next: { [weak self] data in
            self?.receiveFeed(data, generation: generation)
        }, error: { [weak self] _ in
            self?.failFeed(UpdateAppcast.failure(.downloadError, L.appUpdate.errorFailedUpdating), generation: generation)
        }))
    }

    override func fetchArchive(_ item: SUAppcastItem, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let internalUrl = item.internalUrl else {
            completion(.failure(UpdateAppcast.failure(.downloadError, L.appUpdate.errorNoInternal)))
            return
        }
        let link = inApp(for: internalUrl as NSString, context: context, peerId: nil, openInfo: { _, _, _, _ in }, hashtag: nil, command: nil, applyProxy: nil, confirm: false)
        guard case let .followResolvedName(_, username, messageId, _, context, _, _) = link, let messageId else {
            completion(.failure(UpdateAppcast.failure(.downloadError, L.appUpdate.errorWrongInternal)))
            return
        }
        let generation = UUID()
        archiveGeneration = generation
        archiveDisposable.set(downloadAppUpdate(account: context.account, source: username, messageId: messageId).start(next: { [weak self] result in
            let export: OwnedArchive?
            if case let .finished(path) = result {
                export = OwnedArchive(path: path)
            } else {
                export = nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.archiveGeneration == generation else {
                    return
                }
                switch result {
                case let .started(total):
                    self.showDownloadDidReceiveExpectedContentLength(UInt64(max(0, total)))
                case let .progress(current, total):
                    self.updateSharedState { $0.withUpdatedLoadingState(.loading(item: item, current: Int(current), total: Int(total))) }
                case .finished:
                    self.archiveGeneration = UUID()
                    completion(Result { try self.storeArchive(export!.url, item: item) })
                }
            }
        }, error: { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.archiveGeneration == generation else {
                    return
                }
                self.archiveGeneration = UUID()
                completion(.failure(UpdateAppcast.failure(.downloadError, L.appUpdate.errorFailedDownload)))
            }
        }))
    }

    override func abortUpdate() {
        archiveGeneration = UUID()
        feedDisposable.set(nil)
        archiveDisposable.set(nil)
        super.abortUpdate()
    }
}
#endif
