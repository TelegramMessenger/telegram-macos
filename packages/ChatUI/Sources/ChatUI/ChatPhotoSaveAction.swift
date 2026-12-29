import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import SwiftSignalKit
import TelegramMedia
import TelegramMediaResources
import FeatureNavigation

enum ChatPhotoSaveAction {
    struct Item {
        let message: EngineRawMessage
        let image: TelegramMediaImage
        let representation: TelegramMediaImageRepresentation
    }

    enum SaveError: Error {
        case unavailable
        case download
        case write
    }

    static func fileName(timestamp: Int32, messageId: Int32) -> String {
        let date = fileNameDateFormatter("yyyy-MM-dd_HH-mm-ss").string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
        return "photo_\(date)_\(messageId).jpg"
    }

    static func items(from messages: [EngineRawMessage], cachedData: EngineCachedPeerData?) -> [Item] {
        var seen = Set<EngineMessage.Id>()
        return messages.sorted { $0.index < $1.index }.compactMap { message in
            guard seen.insert(message.id).inserted,
                  message.adAttribute == nil,
                  !message.containsSecretMedia,
                  !message.isCopyProtected(cachedData: cachedData),
                  let image = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage,
                  let representation = image.representations.max(by: {
                      Int64($0.dimensions.width) * Int64($0.dimensions.height) < Int64($1.dimensions.width) * Int64($1.dimensions.height)
                  }) else {
                return nil
            }
            return Item(message: message, image: image, representation: representation)
        }
    }

    static func path(for item: Item, context: any AccountContextProtocol) -> Signal<String, SaveError> {
        let reference = ImageMediaReference.message(message: MessageReference(item.message), media: item.image)
        let export = MediaExport(reference.resourceReference(item.representation.resource), location: reference.userLocation, from: context.account.postbox, for: context.window)
        return export.download() |> mapToSignal(export.unlessForbidden) |> map { $0.storagePath } |> mapError { _ in .download }
    }

    static func save(_ messages: [EngineRawMessage], chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        let window = context.window
        FeatureFilePanelsHooks.selectFolder(for: window) { directory in
            let ids = Set(messages.map(\.id))
            let currentItems = context.engine.data.get(
                TelegramEngine.EngineData.Item.Messages.Messages(ids: ids),
                EngineDataMap(Set(ids.map(\.peerId)).map { TelegramEngine.EngineData.Item.Peer.CachedData(id: $0) })
            ) |> map { current, cached in
                messages.flatMap { items(from: [current[$0.id]?._asMessage() ?? $0], cachedData: cached[$0.id.peerId] ?? nil) }
            }
            |> castError(SaveError.self)
            |> mapToSignal { items -> Signal<[URL], SaveError> in
                guard !items.isEmpty else { return .fail(.unavailable) }
                return combineLatest(items.map { path(for: $0, context: context) })
                |> take(1)
                |> mapToSignal { paths -> Signal<[URL], SaveError> in
                    return Signal { subscriber in
                        let cancelled = Atomic(value: false)
                        Queue.concurrentDefaultQueue().async {
                            let files = zip(items, paths).map { item, path in
                                ChatPhotoBatchWriter.File(source: URL(fileURLWithPath: path), name: fileName(timestamp: item.message.timestamp, messageId: item.message.id.id))
                            }
                            do {
                                let saved = try ChatPhotoBatchWriter.copy(files, to: URL(fileURLWithPath: directory, isDirectory: true), cancelled: { cancelled.with { $0 } })
                                if !cancelled.with({ $0 }) {
                                    subscriber.putNext(saved)
                                    subscriber.putCompletion()
                                }
                            } catch {
                                if !cancelled.with({ $0 }) { subscriber.putError(.write) }
                            }
                        }
                        return ActionDisposable { _ = cancelled.swap(true) }
                    }
                }
            }
            _ = pendingToast(currentItems, for: window).startStandalone(next: { _ in
                FeatureFilePanelsHooks.showSavedPathSuccess(directory)
            }, error: { _ in
                LoomAppUI.info(L.unscoped.unknownError, for: window)
            })
        }
    }
}
