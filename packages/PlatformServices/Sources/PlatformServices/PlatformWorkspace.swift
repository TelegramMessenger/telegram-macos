import Foundation

public enum PlatformWorkspaceEvent: CaseIterable {
    case willSleep
    case didWake
    case screensDidSleep
    case screensDidWake
    case sessionDidResignActive
    case sessionDidBecomeActive
    case screenDidLock
    case screenDidUnlock
}

public protocol PlatformRunningApplication: AnyObject {
    var localizedName: String? { get }
    var bundleIdentifier: String? { get }
    var canActivate: Bool { get }
    var isTerminated: Bool { get }
    var isCurrent: Bool { get }
    func activate()
}

public protocol PlatformWorkspace: AnyObject {
    var defaultDownloadDirectory: String { get }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication?
    var frontmostApplication: PlatformRunningApplication? { get }
    @discardableResult func open(_ url: URL) -> Bool
    func open(_ urls: [URL], withApplicationAt application: URL)
    @discardableResult func openFile(_ path: String) -> Bool
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool
    var revealsFiles: Bool { get }
    func activateFileViewerSelecting(_ urls: [URL])
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL?
    func urlForApplication(toOpen url: URL) -> URL?
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage?
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage?
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void)
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?)
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool)
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformWorkspace {
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) { completion(nil) }
}

public enum PlatformAccessibilityTextChange { case selectedTextChanged, valueChanged }

public protocol PlatformAccessibility: AnyObject {
    func post(_ change: PlatformAccessibilityTextChange, for element: AnyObject)
    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any]
    func audit(_ root: AnyObject) -> [String]
    func element(for node: PlatformAccessibilityNode) -> AnyObject
    func exposed(_ elements: [Any]) -> [Any]
    func exposedAncestor(of element: Any) -> Any?
    func role(of element: Any) -> PlatformAccessibilityRole?
    func screenFrame(of element: Any) -> CGRect
    func spokenText(of element: Any) -> String?
    func children(of element: Any) -> [Any]
    var reduceMotion: Bool { get }
    var reduceTransparency: Bool { get }
    var voiceOverEnabled: Bool { get }
    func announce(_ text: String)
    var switchControlEnabled: Bool { get }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation
    func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformAccessibility {
    func post(_ change: PlatformAccessibilityTextChange, for element: AnyObject) {}
}
