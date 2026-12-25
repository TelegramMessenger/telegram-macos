import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsMicrophoneTests: XCTestCase {
    private final class FakeSource: WindowsMicrophoneSource {
        let sampleRate = 44_100
        private let lock = NSLock()
        private var replies: [WindowsMicrophoneReply] = []
        private var closings = 0
        var closed: Int { lock.withLock { closings } }

        func add(_ reply: WindowsMicrophoneReply) { lock.withLock { replies.append(reply) } }
        func read() -> WindowsMicrophoneReply { lock.withLock { replies.isEmpty ? .nothing : replies.removeFirst() } }
        func close() { lock.withLock { closings += 1 } }
    }

    private final class FakeHost: WindowsMicrophoneHost {
        let source = FakeSource()
        var failure: WindowsMicrophoneFailure?
        var endpoints: [String?] = []
        var ready: () -> Void = {}

        func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
            endpoints.append(endpoint)
            self.ready = ready
            ready()
            return failure.map { .failure($0) } ?? .success(source)
        }

        func answer(_ replies: WindowsMicrophoneReply...) {
            replies.forEach(source.add)
            ready()
        }
    }

    private let host = FakeHost()
    private let queue = DispatchQueue(label: "microphone")
    private var events: [PlatformMicrophoneEvent] = []
    private var heard: [PlatformMicrophoneEvent] { queue.sync { events } }

    private func start(_ uniqueID: String? = nil) throws -> WindowsMicrophone {
        try WindowsMicrophone.start(host, uniqueID: uniqueID, on: queue) { [unowned self] in self.events.append($0) }
    }

    func testStoppingCanReleaseAnOwnerThatStopsTheSameMicrophone() throws {
        let stopped = expectation(description: "Microphone stopped")
        weak var owner: PlatformMicrophone?
        let microphone = try WindowsMicrophone.start(host, uniqueID: nil, on: queue) { [token = PlatformBlockObservation { owner?.stop() }] _ in
            token.cancel()
        }
        owner = microphone
        queue.async { microphone.stop(); stopped.fulfill() }
        wait(for: [stopped], timeout: 3)
        XCTAssertEqual(host.source.closed, 1)
    }

    func testTheDefaultAndAChosenDeviceAreOpened() throws {
        XCTAssertEqual(try start().sampleRate, 44_100)
        _ = try start("{0.0.1.00000000}.{a}")
        XCTAssertEqual(host.endpoints, [nil, "{0.0.1.00000000}.{a}"])
    }

    func testTheDevicesOfWindowsStartTheMicrophone() throws {
        let devices = WindowsCaptureDevices(microphone: host)
        XCTAssertEqual(try devices.startMicrophone(uniqueID: "{0.0.1.00000000}.{a}", on: queue) { _ in }.sampleRate, 44_100)
        XCTAssertEqual(host.endpoints, ["{0.0.1.00000000}.{a}"])
        host.failure = WindowsMicrophoneFailure(.denied)
        XCTAssertThrowsError(try devices.startMicrophone(uniqueID: nil, on: queue) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
        XCTAssertThrowsError(try WindowsCaptureDevices().startMicrophone(uniqueID: nil, on: queue) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .unavailable) }
    }

    func testDeniedAccessAndAMissingDeviceAreDifferentErrors() {
        let errors: [(WindowsMicrophoneEnd, PlatformMicrophoneError)] = [(.denied, .denied), (.unavailable, .unavailable), (.lost, .unavailable)]
        for (end, expected) in errors {
            host.failure = WindowsMicrophoneFailure(end)
            XCTAssertThrowsError(try start()) { XCTAssertEqual($0 as? PlatformMicrophoneError, expected) }
        }
    }

    func testBuffersArriveInOrderOnTheQueue() throws {
        let microphone = try start()
        for index in 0..<200 { host.answer(.sound([UInt8(index), 0])) }
        DispatchQueue.concurrentPerform(iterations: 4) { _ in host.ready() }
        XCTAssertEqual(heard, (0..<200).map { .sound([UInt8($0), 0]) })
        microphone.stop()
    }

    func testSoundThatCameBeforeTheStartReturnedIsDelivered() throws {
        host.source.add(.sound([1, 0]))
        let microphone = try start()
        XCTAssertEqual(heard, [.sound([1, 0])])
        microphone.stop()
    }

    func testAnotherDefaultDeviceIsReportedBetweenItsBuffers() throws {
        let microphone = try start()
        host.answer(.sound([1, 0]), .routeChanged, .sound([2, 0]))
        XCTAssertEqual(heard, [.sound([1, 0]), .routeChanged, .sound([2, 0])])
        microphone.stop()
    }

    func testAnUnpluggedDeviceIsLostOnceAfterItsLastSound() throws {
        let microphone = try start()
        host.answer(.sound([1, 0]), .ended(.lost))
        host.answer(.sound([2, 0]))
        XCTAssertEqual(heard, [.sound([1, 0]), .lost])
        microphone.stop()
        XCTAssertEqual(host.source.closed, 1)
    }

    func testAccessThatIsTakenAwayDuringARecordingEndsIt() throws {
        let microphone = try start()
        host.answer(.ended(.denied))
        XCTAssertEqual(heard, [.lost])
        microphone.stop()
    }

    func testStoppingInsideTheHandlerIsTheLastEvent() throws {
        var microphone: WindowsMicrophone?
        microphone = try WindowsMicrophone.start(host, uniqueID: nil, on: queue) { [unowned self] event in
            self.events.append(event)
            microphone?.stop()
        }
        host.answer(.sound([1, 0]), .sound([2, 0]))
        XCTAssertEqual(heard, [.sound([1, 0])])
        XCTAssertEqual(host.source.closed, 1)
    }

    func testNothingArrivesAfterStopOrRelease() throws {
        var microphone: WindowsMicrophone? = try start()
        microphone?.stop()
        microphone?.stop()
        host.answer(.sound([1, 0]), .ended(.lost))
        XCTAssertEqual(heard, [])
        XCTAssertEqual(host.source.closed, 1)
        microphone = try start()
        queue.sync {}
        events = []
        microphone = nil
        host.answer(.sound([3, 0]))
        XCTAssertEqual(heard, [])
        XCTAssertEqual(host.source.closed, 2)
    }
}
