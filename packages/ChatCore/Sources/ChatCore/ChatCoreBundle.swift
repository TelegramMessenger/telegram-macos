import Foundation

public enum ChatCoreBundle {
    private final class Finder {}

    public static var overrideBundle: Bundle?

    public static var bundle: Bundle {
        if let overrideBundle {
            return overrideBundle
        }
        return resolved
    }

    private static let resolved: Bundle = {
        let bundleName = "ChatUI_ChatUI.bundle"
        let finderBundle = Bundle(for: Finder.self)
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(bundleName),
            Bundle.main.bundleURL.appendingPathComponent(bundleName),
            finderBundle.resourceURL?.appendingPathComponent(bundleName),
            finderBundle.bundleURL.appendingPathComponent(bundleName),
            finderBundle.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName),
            finderBundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(bundleName),
            finderBundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(bundleName),
        ]
        for candidate in candidates {
            if let url = candidate, let bundle = Bundle(url: url) {
                return bundle
            }
        }
        if let loaded = Bundle.allBundles.first(where: { $0.bundleURL.lastPathComponent == bundleName }) {
            return loaded
        }
        return Bundle.main
    }()
}
