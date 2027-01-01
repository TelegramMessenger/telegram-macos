import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformScreenSharingTests: XCTestCase {
    private final class Sources: PlatformListedScreenSharing {
        var screens: [PlatformShareSource] = [], windows: [PlatformShareSource] = []

        func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) {
            (screens, windows)
        }

        func preview(of _: String, _: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
    }

    func testSharingIsAvailableExactlyWhereTheSystemListsSources() {
        let previous = Platform.current
        defer { Platform.install(previous) }
        for sharing in [nil, Sources()] {
            Platform.install(Platform.headless(screenSharing: sharing))
            XCTAssertEqual([Platform.current.screens.captureAvailable, Platform.current.screens.requestCaptureAccess()], [sharing != nil, sharing != nil])
        }
    }

    func testIdentifiersAreTheOnesOfTheEngine() throws {
        let targets: [(PlatformShareSource.Kind, Int, String)] = [
            (.screen, 0, "desktop_capturer_screen_0"), (.window, 65_538, "desktop_capturer_window_65538"), (.window, -2, "desktop_capturer_window_-2"),
        ]
        for (kind, number, id) in targets {
            XCTAssertEqual(PlatformShareSource.identifier(kind, number), id)
            let target = try XCTUnwrap(PlatformShareSource.target(of: id))
            XCTAssertEqual(target.kind, kind)
            XCTAssertEqual(target.number, number)
        }
        for id in ["", "7", "desktop_capturer_pipewire", "desktop_capturer_screen_", "desktop_capturer_screen_-1", "desktop_capturer_screen_+0",
                   "desktop_capturer_window_0", "desktop_capturer_window_042", "desktop_capturer_window_x"] {
            XCTAssertNil(PlatformShareSource.target(of: id), id)
        }
    }
}
