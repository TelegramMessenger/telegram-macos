import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsExecutionStateTests: XCTestCase {
    private final class System {
        private let lock = NSLock()
        private var states: [ObjectIdentifier: [UInt32]] = [:]
        private var threads: [Thread] = []
        private var refused: UInt32 = 0

        var log: [[UInt32]] { lock.withLock { threads.map { states[ObjectIdentifier($0)] ?? [] } } }
        func refuse(_ state: WindowsExecutionState) { lock.withLock { refused = state.rawValue } }

        func apply(_ state: WindowsExecutionState) -> Bool {
            lock.withLock {
                let thread = Thread.current
                if !threads.contains(where: { $0 === thread }) { threads.append(thread) }
                states[ObjectIdentifier(thread), default: []].append(state.rawValue)
                return state.rawValue & refused == 0
            }
        }
    }

    private let system = System()
    private lazy var awake = WindowsDisplayAwake { [system] _ in WindowsThreadPowerRequest(apply: system.apply) }

    func testEveryCallOfARequestRunsOnItsOwnThread() throws {
        let video = try XCTUnwrap(awake.request(reason: "Video Playing"))
        let call = try XCTUnwrap(awake.request(reason: "Group Call"))
        XCTAssertEqual(system.log, [[0x8000_0001, 0x8000_0003], [0x8000_0001, 0x8000_0003]])
        DispatchQueue.global().sync { video.cancel() }
        XCTAssertEqual(system.log, [[0x8000_0001, 0x8000_0003, 0x8000_0001, 0x8000_0000], [0x8000_0001, 0x8000_0003]])
        call.cancel()
        XCTAssertEqual(system.log[1], [0x8000_0001, 0x8000_0003, 0x8000_0001, 0x8000_0000])
    }

    func testARefusedDisplayReleasesTheSystem() {
        system.refuse(.display)
        XCTAssertNil(awake.request(reason: "Video Playing"))
        XCTAssertEqual(system.log, [[0x8000_0001, 0x8000_0003, 0x8000_0000]])
        system.refuse([])
        XCTAssertNotNil(awake.request(reason: "Video Playing"))
    }

    func testAClosedRequestIgnoresLaterCalls() {
        let request = WindowsThreadPowerRequest(apply: system.apply)
        XCTAssertTrue(request.set(.display))
        request.close()
        request.close()
        XCTAssertFalse(request.set(.system))
        request.clear(.display)
        XCTAssertEqual(system.log, [[0x8000_0002]])
    }

    func testConcurrentRequestsAllEnd() {
        DispatchQueue.concurrentPerform(iterations: 64) { _ in awakeRequest()?.cancel() }
        XCTAssertEqual(system.log.count, 64)
        XCTAssertTrue(system.log.allSatisfy { $0.last == 0x8000_0000 })
    }

    private func awakeRequest() -> PlatformObservation? {
        WindowsDisplayAwake { [system] _ in WindowsThreadPowerRequest(apply: system.apply) }.request(reason: "Video Playing")
    }

    #if os(Windows)
    func testWindowsAcceptsTheRequest() throws {
        let app = WindowsApplication(host: WindowsApplicationTests.Host())
        let video = try XCTUnwrap(app.keepDisplayAwake(reason: "Video Playing"))
        let call = try XCTUnwrap(app.keepDisplayAwake(reason: "Group Call"))
        video.cancel()
        call.cancel()
        XCTAssertNotNil(app.keepDisplayAwake(reason: "Video Playing"))
    }
    #else
    func testOtherSystemsHaveNoRequest() {
        XCTAssertNil(WindowsDisplayAwake.system)
    }
    #endif
}
