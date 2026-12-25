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
    var bundleURL: URL? { get }
    var canActivate: Bool { get }
    var isTerminated: Bool { get }
    var isCurrent: Bool { get }
    func activate()
    @discardableResult func terminate() -> Bool
}

public extension PlatformRunningApplication {
    var bundleURL: URL? { nil }
    @discardableResult func terminate() -> Bool { false }
}

public protocol PlatformWorkspace: AnyObject {
    var defaultDownloadDirectory: String { get }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication?
    var frontmostApplication: PlatformRunningApplication? { get }
    func runningApplications(withBundleIdentifier bundleIdentifier: String) -> [PlatformRunningApplication]
    func observeRunningApplications(withBundleIdentifier bundleIdentifier: String, _ handler: @escaping () -> Void) -> PlatformObservation
    @discardableResult func open(_ url: URL) -> Bool
    @discardableResult func openCapturePrivacySettings(for device: PlatformCaptureDevice) -> Bool
    func open(_ urls: [URL], withApplicationAt application: URL)
    @discardableResult func openFile(_ path: String) -> Bool
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool
    var revealsFiles: Bool { get }
    func activateFileViewerSelecting(_ urls: [URL])
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL?
    func urlsForApplications(withBundleIdentifier bundleIdentifier: String) -> [URL]
    func urlForApplication(toOpen url: URL) -> URL?
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage?
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage?
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void)
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?)
    func trash(_ item: URL) throws -> URL?
    func markDownloaded(_ file: URL)
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool)
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String)
    var isScreenLocked: Bool? { get }
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformWorkspace {
    @discardableResult func openCapturePrivacySettings(for device: PlatformCaptureDevice) -> Bool { false }
    var isScreenLocked: Bool? { nil }
    func runningApplications(withBundleIdentifier bundleIdentifier: String) -> [PlatformRunningApplication] { [] }
    func observeRunningApplications(withBundleIdentifier bundleIdentifier: String, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func urlsForApplications(withBundleIdentifier bundleIdentifier: String) -> [URL] { urlForApplication(withBundleIdentifier: bundleIdentifier).map { [$0] } ?? [] }
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {}
    func trash(_ item: URL) throws -> URL? { throw CocoaError(.featureUnsupported) }
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) { completion(nil) }
}

public protocol PlatformAccessibility: AnyObject {
    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any]
    func audit(_ root: AnyObject) -> [String]
    func element(for node: PlatformAccessibilityNode) -> AnyObject
    func exposed(_ elements: [Any]) -> [Any]
    func exposedAncestor(of element: Any) -> Any?
    func role(of element: Any) -> PlatformAccessibilityRole?
    func screenFrame(of element: Any) -> CGRect
    func spokenText(of element: Any) -> String?
    func children(of element: Any) -> [Any]
    func inspect(_ object: AnyObject) -> PlatformInspectedElement?
    var reduceMotion: Bool { get }
    var reduceTransparency: Bool { get }
    var voiceOverEnabled: Bool { get }
    func announce(_ text: String)
    func textChanged(in element: AnyObject, selection: Bool)
    var switchControlEnabled: Bool { get }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation
    func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformAccessibility { func textChanged(in _: AnyObject, selection _: Bool) {} }
