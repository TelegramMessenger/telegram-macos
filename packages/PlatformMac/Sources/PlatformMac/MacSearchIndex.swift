import AppKit
import CoreSpotlight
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
        var encoded: (image: PlatformImage, png: Data?)?
        add(entries.map { entry in
            if let image = entry.thumbnail, encoded?.image != image { encoded = (image, Self.png(image)) }
            let attributes = CSSearchableItemAttributeSet(itemContentType: kUTTypeData as String)
            attributes.title = entry.title
            attributes.contentDescription = entry.detail
            attributes.thumbnailData = entry.thumbnail == nil ? nil : encoded?.png
            attributes.creator = "Telegram"
            attributes.kind = entry.kind
            return CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: Bundle.main.bundleIdentifier, attributeSet: attributes)
        })
    }

    func remove(ids: [String]) { delete(ids) }

    private static func png(_ image: PlatformImage) -> Data? {
        image.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

public extension PlatformSearchIndex {
    func open(_ activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        onRequest?(.open(id: id, terms: []))
    }
}
