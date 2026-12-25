import PlatformServices
import XCTest

final class PlatformScreenSharingTests: XCTestCase {
    private final class Sources: PlatformListedScreenSharing {
        func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) { ([], []) }
        func repeatReading(_: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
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
}
