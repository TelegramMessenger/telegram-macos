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
#elseif os(Linux)
@testable import ClientApp
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class ClientMicrophoneTests: XCTestCase {
    func testTenSecondsOfTheMicrophoneAreRecorded() throws {
        guard let path = ProcessInfo.processInfo.environment["CLIENT_MICROPHONE_RECORDING"] else { throw XCTSkip("CLIENT_MICROPHONE_RECORDING names no file for the recording") }
        var sound: [UInt8] = [], others: [PlatformMicrophoneEvent] = []
        let isFull = expectation(description: "ten seconds are recorded"), queue = DispatchQueue(label: "microphone"), started = Date()
        isFull.assertForOverFulfill = false
        let microphone = try LinuxCaptureDevices(microphone: ClientServices.microphone).startMicrophone(uniqueID: nil, on: queue) { event in
            if case let .sound(bytes) = event { sound += bytes } else { others.append(event) }
            if sound.count >= 960_000 || !others.isEmpty { isFull.fulfill() }
        }
        wait(for: [isFull], timeout: 15)
        microphone.stop()
        try queue.sync {
            try Data(sound).write(to: URL(fileURLWithPath: path))
            XCTAssertEqual(others, [])
            XCTAssertEqual(microphone.sampleRate, 48000)
            XCTAssertEqual(Date().timeIntervalSince(started), 10, accuracy: 0.5)
            XCTAssertGreaterThan(sound.enumerated().map { $0.offset % 2 == 1 ? Int8(bitPattern: $0.element).magnitude : 0 }.max() ?? 0, 1)
        }
    }
}
#endif
