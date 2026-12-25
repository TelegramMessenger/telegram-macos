import PlatformServices
import TelegramUtils
import XCTest

final class SystemSettingsTests: XCTestCase {
    private let workspace = SettingsWorkspace()
    private let platform = Platform.current

    override func setUp() {
        super.setUp()
        Platform.install(Platform.headless(workspace: workspace))
    }

    override func tearDown() {
        Platform.install(platform)
        super.tearDown()
    }

    func testNotificationsAskThePlatformForItsPageBeforeTheMacAddress() {
        workspace.pages = [.notifications]
        XCTAssertTrue(openSystemSettings(.notifications))
        XCTAssertEqual(workspace.asked, [.notifications])
        XCTAssertTrue(workspace.urls.isEmpty)
    }

    func testNotificationsKeepTheMacAddressWhenThePlatformHasNoPage() {
        workspace.accepts = true
        XCTAssertTrue(openSystemSettings(.notifications))
        XCTAssertEqual(workspace.urls, ["x-apple.systempreferences:com.apple.preference.notifications"])
    }

    func testMicrophoneAndCameraAskTheirPages() {
        workspace.pages = [.microphone, .camera]
        XCTAssertTrue(openSystemSettings(.microphone))
        XCTAssertTrue(openSystemSettings(.camera))
        XCTAssertEqual(workspace.asked, [.microphone, .camera])
        workspace.pages = []
        XCTAssertFalse(openSystemSettings(.camera))
    }

    func testSecurityPagesKeepTheirMacAddressesAndNoneOpensNothing() {
        workspace.accepts = true
        XCTAssertTrue(openSystemSettings(.sharing))
        XCTAssertTrue(openSystemSettings(.speechRecognition))
        XCTAssertEqual(workspace.urls, ["x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                                        "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"])
        XCTAssertFalse(openSystemSettings(.none))
        workspace.accepts = false
        XCTAssertFalse(openSystemSettings(.accessibility))
    }
}

private final class SettingsWorkspace: PlatformWorkspace {
    var pages: Set<PlatformSettingsPage> = []
    var asked: [PlatformSettingsPage] = []
    var accepts = false
    var urls: [String] = []

    func openSettingsPage(_ page: PlatformSettingsPage) -> Bool { asked.append(page); return pages.contains(page) }
    func open(_ url: URL) -> Bool { urls.append(url.absoluteString); return accepts }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { nil }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    let revealsFiles = false
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
    func markDownloaded(_ file: URL) {}
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
}
