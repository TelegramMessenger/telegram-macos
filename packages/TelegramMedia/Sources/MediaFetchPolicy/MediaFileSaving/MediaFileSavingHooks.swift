import PlatformServices

public struct MediaFileSavingHooks {
    public let savePanel: (String, String, PlatformWindow, String?) -> Void
    public let showSavedPathSuccess: (String) -> Void
    public let activeWindow: () -> PlatformWindow?

    public init(savePanel: @escaping (String, String, PlatformWindow, String?) -> Void = { _, _, _, _ in },
                showSavedPathSuccess: @escaping (String) -> Void = { _ in },
                activeWindow: @escaping () -> PlatformWindow? = { nil }) {
        self.savePanel = savePanel
        self.showSavedPathSuccess = showSavedPathSuccess
        self.activeWindow = activeWindow
    }

    private(set) static var installed: MediaFileSavingHooks?

    public static var shared: MediaFileSavingHooks {
        guard let hooks = installed else {
            fatalError("MediaFileSavingHooks.install must be called before media file saving is used")
        }
        return hooks
    }

    public static func install(_ hooks: MediaFileSavingHooks) {
        installed = hooks
    }
}
