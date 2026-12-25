import PlatformServices
import TelegramUtils
import XCTest

final class SystemSettingsTests: XCTestCase {
    func testThePagesOfTheSettingsAreAskedFromThePlatform() {
        let platform = Platform.current, workspace = SettingsWorkspace()
        Platform.install(Platform.headless(workspace: workspace))
        defer { Platform.install(platform) }
        for category in [SystemSettingsCategory.notifications, .microphone, .camera, .none] { openSystemSettings(category) }
        XCTAssertEqual(workspace.asked, [.notifications, .microphone, .camera])
    }
}

private final class SettingsWorkspace: PlatformWorkspace {
    var asked: [PlatformSettingsPage] = []
    let revealsFiles = false
    let frontmostApplication: PlatformRunningApplication? = nil

    func openSettingsPage(_ page: PlatformSettingsPage) -> Bool {
        asked.append(page)
        return true
    }
    func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {}
    func markDownloaded(_ file: URL) {}
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}
