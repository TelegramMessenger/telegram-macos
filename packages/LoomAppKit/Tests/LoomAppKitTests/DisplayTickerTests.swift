@testable import LoomAppKit
import XCTest

final class DisplayTickerTests: XCTestCase {
    func testTicksRiseWithTheDisplayAndEndWithTheLastFrame() throws {
        let window = Window(contentRect: CGRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let url = try XCTUnwrap(Bundle.module.url(forResource: "window.layout", withExtension: "loomb", subdirectory: "Loom"))
        let view = LoomPlatformView.openPage(document: try Document(data: Data(contentsOf: url), limits: .bundled), frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        let ended = expectation(description: "ended")
        var before = 0, times: [TimeInterval] = []
        let ticker = DisplayTicker { before += 1 }
        ticker.start(on: view) { time in
            times.append(time)
            if times.count == 5 { ended.fulfill() }
            return times.count < 5
        }
        XCTAssertTrue(ticker.isRunning)
        wait(for: [ended], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(times.count, 5)
        XCTAssertEqual(before, 5)
        XCTAssertEqual(times, times.sorted())
        XCTAssertFalse(ticker.isRunning)
    }
}
