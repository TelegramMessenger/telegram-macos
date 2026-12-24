import Foundation
import PlatformServices

final class SessionSignals: PlatformWorkspace {
    private static let shared = SessionSignals()
    static func install() { Platform.install(Platform.headless(workspace: shared)) }
    static func send(_ event: PlatformWorkspaceEvent) { shared.observers.values.filter { $0.0 == event }.forEach { $0.1() } }

    private var observers: [UUID: (PlatformWorkspaceEvent, () -> Void)] = [:]

    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        observers[id] = (event, handler)
        return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
    }

    let defaultDownloadDirectory = "", revealsFiles = false
    let frontmostApplication: PlatformRunningApplication? = nil
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {}
    func markDownloaded(_ file: URL) {}
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
}
