import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest
@testable import ChatExportUI

private final class FixedWorkspace: StandInWorkspace, PlatformWorkspace {
    let defaultDownloadDirectory = "/tmp/Exports Ünïcode"
}

final class ExportFolderTests: XCTestCase {
    func testInitialStateUsesTheWorkspaceDownloadDirectory() {
        let platform = Platform.current
        Platform.install(Platform.headless(workspace: FixedWorkspace()))
        defer { Platform.install(platform) }
        XCTAssertEqual(ChatExportLoomScreens.initialState, ["folder": .record(["path": .string("/tmp/Exports Ünïcode")])])
    }
}
