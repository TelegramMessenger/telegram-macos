#if !os(macOS)
import Foundation
import LoomCore
import LoomSignalBridge
import PlatformServices
import XCTest

final class DisplayTickerTests: XCTestCase {
    private final class Display: LoomFrameHost, LoomFrameDriver {
        var tick: ((Double) -> Void)?
        var frameWindow: LoomHostWindow? { nil }
        var frameScreenRate: Int? { 144 }
        func showsFrames(ignoringOcclusion: Bool) -> Bool { true }
        func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? { nil }
        func observeFrameWindow(_ window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void { {} }
        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            self.tick = tick
            return { [weak self] in self?.tick = nil }
        }
    }

    func testEveryFrameOfAFastDisplayGetsATimeOfItsOwn() {
        let display = Display(), ticker = DisplayTicker()
        var times: [TimeInterval] = []
        ticker.start(on: display) { times.append($0); return times.count < 72 }
        let start = PlatformClock.now
        for frame in 0 ..< 72 {
            while PlatformClock.now - start < Double(frame) / 144 {}
            display.tick?(1.0 / 144)
        }
        XCTAssertFalse(ticker.isRunning)
        XCTAssertNil(display.tick)
        XCTAssertEqual(times.count, 72)
        XCTAssertEqual(zip(times, times.dropFirst()).filter { $0 >= $1 }.count, 0, "frames that stand still")
        XCTAssertEqual(times[0], start + 1.0 / 60, accuracy: 0.05)
    }
}
#endif
