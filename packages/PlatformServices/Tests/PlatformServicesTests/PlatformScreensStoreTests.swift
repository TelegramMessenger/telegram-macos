import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformScreensStoreTests: XCTestCase {
    private let source = StandInDisplaySource<PlatformScreen>([])
    private lazy var screens = PlatformScreensStore(initial: [], readLayout: source.currentMonitors, readScreens: { $0 }, observeChanges: source.observeDisplayChanges)

    private func screen(taskbar: CGFloat = 0) -> PlatformScreen {
        PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: taskbar, width: 1920, height: 1080 - taskbar),
                       backingScaleFactor: 1, maximumFramesPerSecond: 60)
    }

    func testNestedChangesSupersedePendingDeliveryEvenWhenRestored() {
        source.state = [screen()]
        var heights: [CGFloat?] = []
        let observations = (0..<2).map { _ in
            screens.observeParameters { [unowned self] in
                heights.append(self.screens.main?.visibleFrame.minY)
                if heights.count == 1 { self.source.emitChange([self.screen(taskbar: 32)]) }
                else if heights.count == 2 { self.source.emitChange([self.screen(taskbar: 48)]) }
            }
        }
        source.emitChange([screen(taskbar: 48)])
        observations.forEach { $0.cancel() }
        XCTAssertEqual(heights, [48, 32, 48, 48])
    }

    func testCancellationDuringAChangeSkipsThePendingObserver() {
        source.state = [screen()]
        var observations: [PlatformObservation] = []
        var frames: [CGRect?] = []
        func cancelBoth() {
            frames.append(screens.main?.visibleFrame)
            observations.forEach { $0.cancel() }
        }
        observations = [screens.observeParameters(cancelBoth), screens.observeParameters(cancelBoth)]
        source.emitChange([screen(taskbar: 48)])
        source.emitChange()
        source.emitChange([screen()])
        XCTAssertEqual(frames, [CGRect(x: 0, y: 48, width: 1920, height: 1032)])
    }
}
