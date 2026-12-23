#if os(Windows)
@testable import ClientApp
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class ClientMicrophoneTests: XCTestCase {
    private let devices = WindowsCaptureDevices(microphone: ClientMicrophone())
    private let queue = DispatchQueue(label: "microphone")

    func testAnUnknownDeviceIsAnErrorInsteadOfAWait() {
        XCTAssertThrowsError(try devices.startMicrophone(uniqueID: "{0.0.1.00000000}.{none}", on: queue) { XCTFail("\($0)") }) {
            XCTAssertTrue($0 is PlatformMicrophoneError)
        }
    }

    func testTenSecondsOfTheMicrophoneAreRecorded() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLIENT_MICROPHONE"] == "1", "set CLIENT_MICROPHONE=1 with a microphone connected")
        var started: Date?, count = 0, peak = 0
        let lost = expectation(description: "the device is lost")
        lost.isInverted = true
        try devices.startMicrophone(uniqueID: XCTUnwrap(devices.defaultMicrophone).uniqueID, on: queue) { _ in }.stop()
        let microphone = try devices.startMicrophone(uniqueID: nil, on: queue) { event in
            switch event {
            case let .sound(bytes):
                started = started ?? Date()
                count += bytes.count / 2
                peak = stride(from: 0, to: bytes.count, by: 2).reduce(peak) { max($0, abs(Int(Int16(bitPattern: UInt16(bytes[$1]) | UInt16(bytes[$1 + 1]) << 8)))) }
            case .routeChanged: print("another default device")
            case .lost: lost.fulfill()
            }
        }
        wait(for: [lost], timeout: 10)
        microphone.stop()
        let elapsed = try queue.sync { try -XCTUnwrap(started).timeIntervalSinceNow }
        print("rate \(microphone.sampleRate), \(Double(count) / Double(microphone.sampleRate)) s, peak \(peak)")
        XCTAssertEqual(Double(count) / Double(microphone.sampleRate), elapsed, accuracy: 0.3)
        XCTAssertGreaterThan(peak, 0)
    }
}
#endif
