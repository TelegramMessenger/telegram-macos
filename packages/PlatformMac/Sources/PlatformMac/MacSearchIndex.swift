import CoreSpotlight
import Foundation
import PlatformServices

final class MacSearchIndex: PlatformSearchIndex {
    private let add: ([CSSearchableItem]) -> Void
    private let delete: ([String]) -> Void
    var onRequest: ((PlatformSearchRequest) -> Void)?

    init(add: @escaping ([CSSearchableItem]) -> Void = { CSSearchableIndex.default().indexSearchableItems($0, completionHandler: nil) },
         delete: @escaping ([String]) -> Void = { CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: $0, completionHandler: nil) }) {
        self.add = add
        self.delete = delete
    }

    func update(_ entries: [PlatformSearchEntry]) {
        var thumbnails = PlatformSearchThumbnailCache<Data>()
        add(entries.map { entry in
            let attributes = CSSearchableItemAttributeSet(itemContentType: "public.data")
            attributes.title = entry.title
            attributes.contentDescription = entry.detail
            attributes.thumbnailData = thumbnails.thumbnail(for: entry.thumbnail) { MacBitmapRepresentation($0)?.png }
            attributes.creator = "Telegram"
            attributes.kind = entry.kind
            return CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: Bundle.main.bundleIdentifier, attributeSet: attributes)
        })
    }

    func remove(ids: [String]) { delete(ids) }
}

public extension PlatformSearchIndex {
    func open(_ activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        onRequest?(.open(id: id, terms: []))
    }
}
