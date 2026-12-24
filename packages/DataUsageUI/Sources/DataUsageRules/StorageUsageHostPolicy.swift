import Foundation

public enum StorageUsageTabRoute {
    public static let pagePrefix = "storageUsage:page:"
    public static let videoPrefix = "storage-video:"
    public static let allowedTabs: Set<String> = ["peers", "media", "files", "music", "voice"]

    public static func tab(from imageName: String) -> String? {
        guard imageName.hasPrefix(pagePrefix) else { return nil }
        let tab = String(imageName.dropFirst(pagePrefix.count))
        return allowedTabs.contains(tab) ? tab : nil
    }

    public static func videoKey(from imageName: String) -> String? {
        guard imageName.hasPrefix(videoPrefix) else { return nil }
        return String(imageName.dropFirst(videoPrefix.count))
    }
}

public enum StorageUsageScrollHandoff {
    public enum Decision: Equatable {
        case ignore
        case forwardToOuter(scrollOuterToY: Double?)
    }

    public static func plan(paneTop: Double, topInset: Double, innerOffsetY: Double, outerOffsetY: Double, scrollingDeltaY: Double) -> Decision {
        if paneTop <= topInset + 0.5 || innerOffsetY > 0 {
            guard scrollingDeltaY > 0, innerOffsetY <= 0 else { return .ignore }
            return .forwardToOuter(scrollOuterToY: outerOffsetY + paneTop - topInset)
        }
        return .forwardToOuter(scrollOuterToY: nil)
    }
}

public enum StorageUsageShownCounter {
    public enum Transition: Equatable {
        case none
        case appear
        case disappear
    }

    public static func step(current: Int, shown: Bool) -> (next: Int, transition: Transition) {
        let next = max(0, current + (shown ? 1 : -1))
        if current == 0, next == 1 { return (next, .appear) }
        if current == 1, next == 0 { return (next, .disappear) }
        return (next, .none)
    }
}
