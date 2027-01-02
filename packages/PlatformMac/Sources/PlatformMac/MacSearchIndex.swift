import AppKit
import CoreSpotlight
import PlatformServices

final class MacSearchIndex: PlatformSearchIndex {
    private let add: ([CSSearchableItem]) -> Void
    private let delete: ([String]) -> Void
    private let lock = NSLock()
    private var waiting: [String: PlatformSearchEntry]?
    var onRequest: ((PlatformSearchRequest) -> Void)?

    init(add: @escaping ([CSSearchableItem]) -> Void = { CSSearchableIndex.default().indexSearchableItems($0, completionHandler: nil) },
         delete: @escaping ([String]) -> Void = { CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: $0, completionHandler: nil) }) {
        self.add = add
        self.delete = delete
    }

    func prepare(erasing: Bool, defaults: UserDefaults, clear: @escaping (@escaping (Error?) -> Void) -> Void) {
        let key = "pendingSpotlightErase"
        guard erasing || defaults.bool(forKey: key) else { return }
        let start = lock.withLock {
            guard waiting == nil else { return false }
            waiting = [:]
            defaults.set(true, forKey: key)
            return true
        }
        guard start else { return }
        func erase(_ delay: TimeInterval) {
            clear { [self] error in
                if error != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { erase(min(60, delay * 2)) }
                    return
                }
                lock.withLock {
                    defaults.removeObject(forKey: key)
                    if let waiting, !waiting.isEmpty { publish(Array(waiting.values)) }
                    waiting = nil
                }
            }
        }
        erase(5)
    }

    func update(_ entries: [PlatformSearchEntry]) {
        lock.withLock {
            if waiting == nil { publish(entries) }
            else { entries.forEach { waiting?[$0.id] = $0 } }
        }
    }

    private func publish(_ entries: [PlatformSearchEntry]) {
        var thumbnails = PlatformSearchThumbnailCache<Data>()
        add(entries.map { entry in
            let attributes = CSSearchableItemAttributeSet(itemContentType: "public.data")
            attributes.title = entry.title
            attributes.contentDescription = entry.detail
            attributes.thumbnailData = thumbnails.thumbnail(for: entry.thumbnail) { image in
                guard let native = image.cgImage else { return nil }
                return NSBitmapImageRep(cgImage: native).representation(using: .png, properties: [:])
            }
            attributes.creator = "Telegram"
            attributes.kind = entry.kind
            return CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: Bundle.main.bundleIdentifier, attributeSet: attributes)
        })
    }

    func remove(ids: [String]) {
        lock.withLock {
            ids.forEach { waiting?[$0] = nil }
            delete(ids)
        }
    }
}

public extension PlatformSearchIndex {
    func prepareSpotlight(erasing: Bool) {
        (self as? MacSearchIndex)?.prepare(erasing: erasing, defaults: .standard) {
            CSSearchableIndex.default().deleteAllSearchableItems(completionHandler: $0)
        }
    }

    func open(_ activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        onRequest?(.open(id: id, terms: []))
    }
}
