import Foundation

public enum ChatInputPanelBundle {
    private final class Finder {}

    public static var overrideBundle: Bundle?

    public static var bundle: Bundle { overrideBundle ?? resolved }

    private static let resolved: Bundle = {
        let bundleName = "ChatUI_ChatUI.bundle"
        let finderBundle = Bundle(for: Finder.self)
        let parent = finderBundle.bundleURL.deletingLastPathComponent()
        let grandparent = parent.deletingLastPathComponent()
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL, finderBundle.resourceURL, finderBundle.bundleURL,
                     parent, grandparent, grandparent.deletingLastPathComponent()]
        for case let root? in roots {
            if let bundle = Bundle(url: root.appendingPathComponent(bundleName)) { return bundle }
        }
        return Bundle.allBundles.first { $0.bundleURL.lastPathComponent == bundleName } ?? .main
    }()
}
