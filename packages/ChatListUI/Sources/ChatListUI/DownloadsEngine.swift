import FetchManager
import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func recentDownloadMessages() -> Signal<[Message], NoError> {
        recentDownloadItems(postbox: account.postbox) |> map { items in
            items.compactMap { item in
                item.message.selectDownloadMedia(resourceId: MediaResourceId(item.resourceId))
            }
        }
    }

    func activeDownloadMessages(_ entries: [FetchManagerEntrySummary]) -> Signal<[Message], NoError> {
        let messageEntries: [(id: MessageId, resourceId: MediaResourceId)] = entries.compactMap { entry in
            guard case let .messageId(id) = entry.id.locationKey else { return nil }
            return (id, entry.resourceReference.resource.id)
        }
        guard !messageEntries.isEmpty else { return .single([]) }
        return account.postbox.transaction { transaction in
            messageEntries.compactMap { id, resourceId in
                transaction.getMessage(id)?.selectDownloadMedia(resourceId: resourceId)
            }
        }
    }

    func markRecentDownloadsSeen() -> Signal<Never, NoError> {
        markAllRecentDownloadItemsAsSeen(postbox: account.postbox)
    }

    func clearRecentDownloads() -> Signal<Never, NoError> {
        clearRecentDownloadList(postbox: account.postbox)
    }

    func removeDownloadedFile(messageId: MessageId) -> Signal<Float, NoError> {
        let postbox = account.postbox
        return postbox.transaction { $0.getMessage(messageId) }
        |> mapToSignal { message in
            let resources = message?.file.map { [$0.resource.id] } ?? []
            return postbox.mediaBox.removeCachedResources(resources, force: true, notify: true)
        }
    }
}

private extension Message {
    func selectDownloadMedia(resourceId: MediaResourceId) -> Message? {
        let media = effectiveMedia
        guard let selected = media.first(where: { ($0 as? TelegramMediaFile)?.resource.id == resourceId }) ?? media.first else {
            return nil
        }
        if let file = selected as? TelegramMediaFile, file.resource.id != resourceId,
           let alternative = file.alternativeRepresentations.first(where: { $0.resource.id == resourceId }) {
            return withUpdatedMedia([alternative])
        }
        return withUpdatedMedia([selected])
    }
}
