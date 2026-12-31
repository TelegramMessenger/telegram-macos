import DesktopTestFixtures
import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformScreenSharingTests: XCTestCase, ScreenSharingChecks {
    private final class Sources: PlatformListedScreenSharing {
        var screens: [PlatformShareSource] = [], windows: [PlatformShareSource] = []
        var willRead: () -> Void = {}
        private let repeating: (@escaping () -> Void) -> PlatformObservation

        init(_ repeating: @escaping (@escaping () -> Void) -> PlatformObservation = { _ in PlatformBlockObservation {} }) { self.repeating = repeating }

        func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) {
            willRead()
            return (screens, windows)
        }

        func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { repeating(read) }
        func preview(of _: String, _: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
    }

    private let readers = Listeners<() -> Void>()
    private lazy var sharing = Sources(readers.add)

    func show(_ windows: [Window], monitor: Bool) {
        sharing.windows = windows.map { source($0.number, title: $0.title, width: $0.width) }
        sharing.screens = monitor ? [screen(1, "Screen")] : []
    }

    func onRead(_ check: @escaping () -> Void) { sharing.willRead = check }

    func testSharingIsAvailableExactlyWhereTheSystemListsSources() {
        let previous = Platform.current
        defer { Platform.install(previous) }
        for sharing in [nil, Sources()] {
            Platform.install(Platform.headless(screenSharing: sharing))
            XCTAssertEqual([Platform.current.screens.captureAvailable, Platform.current.screens.requestCaptureAccess()], [sharing != nil, sharing != nil])
        }
    }

    func testObserversHearOnlyAboutChangesUntilTheyCancel() throws {
        try checkSourceChanges(sharing, readers: readers.all)
    }

    func testNothingIsReadForAReleasedObserver() throws {
        try checkSourceChanges(sharing, readers: readers.all, release: true)
    }

    func testTheListIsReadOffTheMainThread() {
        sharing = Sources(Sources.scheduleSourceUpdates)
        checkBackgroundRead(sharing)
    }

    func testKnownWindowsKeepTheirPlacesAndNewOnesGoToTheEnd() {
        let known = [1, 2, 3].map { source($0) }
        XCTAssertEqual(Sources.keepingPlaces(of: [], in: known), known)
        XCTAssertEqual(Sources.keepingPlaces(of: known, in: [source(5), source(3), source(4), source(1, title: "Renamed")]),
                       [source(1, title: "Renamed"), source(3), source(5), source(4)])
        XCTAssertEqual(Sources.keepingPlaces(of: known, in: []), [])
    }

    func testTheHostCanWakeItsMainLoopAfterAReading() {
        var events: [String] = []
        let woken = expectation(description: "The main loop is woken")
        let sharing = Sources { read in
            PlatformBlockObservation.repeating(every: 60) {
                read()
                DispatchQueue.main.async {
                    events.append("wake")
                    woken.fulfill()
                }
            }
        }
        sharing.windows = [source(1)]
        let observation = sharing.observeSources { _ in events.append("list") }
        wait(for: [woken], timeout: 10)
        XCTAssertEqual(events, ["list", "wake"])
        observation.cancel()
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
