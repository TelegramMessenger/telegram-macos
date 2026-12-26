import Foundation
import PlatformServices
import XCTest
@testable import ChatExportUI

private final class FixedWorkspace: PlatformWorkspace {
    let defaultDownloadDirectory = "/tmp/Exports Ünïcode"
    let frontmostApplication: PlatformRunningApplication? = nil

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

final class ExportFolderTests: XCTestCase {
    func testInitialStateUsesTheWorkspaceDownloadDirectory() {
        let platform = Platform.current
        Platform.install(Platform.headless(workspace: FixedWorkspace()))
        defer { Platform.install(platform) }
        XCTAssertEqual(ChatExportLoomScreens.initialState, ["folder": .record(["path": .string("/tmp/Exports Ünïcode")])])
    }
}
