import Foundation

enum StorageUsageTabRoute {
    static let pagePrefix = "storageUsage:page:"
    static let videoPrefix = "storage-video:"
    static let allowedTabs: Set<String> = ["peers", "media", "files", "music", "voice"]

    static func tab(from imageName: String) -> String? {
        guard imageName.hasPrefix(pagePrefix) else { return nil }
        let tab = String(imageName.dropFirst(pagePrefix.count))
        return allowedTabs.contains(tab) ? tab : nil
    }

    static func videoKey(from imageName: String) -> String? {
        guard imageName.hasPrefix(videoPrefix) else { return nil }
        return String(imageName.dropFirst(videoPrefix.count))
    }
}

enum StorageUsageScrollHandoff {
    enum Decision: Equatable {
        case ignore
        case forwardToOuter(scrollOuterToY: Double?)
    }

    static func plan(paneTop: Double, topInset: Double, innerOffsetY: Double, outerOffsetY: Double, scrollingDeltaY: Double) -> Decision {
        if paneTop <= topInset + 0.5 || innerOffsetY > 0 {
            guard scrollingDeltaY > 0, innerOffsetY <= 0 else { return .ignore }
            return .forwardToOuter(scrollOuterToY: outerOffsetY + paneTop - topInset)
        }
        return .forwardToOuter(scrollOuterToY: nil)
    }
}

enum StorageUsageShownCounter {
    enum Transition: Equatable {
        case none
        case appear
        case disappear
    }

    static func step(current: Int, shown: Bool) -> (next: Int, transition: Transition) {
        let next = max(0, current + (shown ? 1 : -1))
        if current == 0, next == 1 { return (next, .appear) }
        if current == 1, next == 0 { return (next, .disappear) }
        return (next, .none)
    }
}
