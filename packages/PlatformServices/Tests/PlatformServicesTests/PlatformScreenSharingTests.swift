import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformScreenSharingTests: XCTestCase {
    private final class Sources: PlatformListedScreenSharing {
        func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) { ([], []) }
        func repeatReading(_: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func preview(of _: String, _: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
    }

    func testSharingIsAvailableExactlyWhereTheSystemListsSources() {
        for sharing in [nil, Sources()] {
            install(Platform.headless(screenSharing: sharing))
            XCTAssertEqual([Platform.current.screens.captureAvailable, Platform.current.screens.requestCaptureAccess()], [sharing != nil, sharing != nil])
        }
    }
}
