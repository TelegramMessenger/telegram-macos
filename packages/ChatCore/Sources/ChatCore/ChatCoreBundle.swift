import Foundation

public enum ChatCoreBundle {
    private final class Finder {}

    public static var overrideBundle: Bundle?

    public static var bundle: Bundle { overrideBundle ?? resolved }

    private static let resolved: Bundle = {
        let own = Bundle(for: Finder.self)
        let folders = [Bundle.main.resourceURL, Bundle.main.bundleURL, own.resourceURL].compactMap { $0 }
            + sequence(first: own.bundleURL) { $0.deletingLastPathComponent() }.prefix(4)
        let candidates = folders.flatMap { [$0.appendingPathComponent("ChatUI_ChatUI.bundle"), $0.appendingPathComponent("ChatUI_ChatUI.resources")] }
        return candidates.lazy.compactMap { Bundle(url: $0) }.first ?? .main
    }()
}
