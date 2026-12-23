import Foundation
import PlatformServices
import XCTest

final class PlatformMicrophoneTests: XCTestCase {
    private let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a"), HeadlessMicrophoneInput(uniqueID: "b")])
    private var events: [PlatformMicrophoneEvent] = []

    private func open(_ uniqueID: String? = nil) throws -> HeadlessMicrophone {
        try XCTUnwrap(devices.startMicrophone(uniqueID: uniqueID, on: .main) { self.events.append($0) } as? HeadlessMicrophone)
    }

    private func samples(_ event: PlatformMicrophoneEvent) -> [Int16] {
        guard case let .sound(bytes) = event else { return [] }
        return (0 ..< bytes.count / 2).map { Int16(bitPattern: UInt16(bytes[2 * $0]) | UInt16(bytes[2 * $0 + 1]) << 8) }
    }

    private func error(_ uniqueID: String?) -> PlatformMicrophoneError? {
        do { _ = try devices.startMicrophone(uniqueID: uniqueID, on: .main) { _ in }; return nil } catch { return error as? PlatformMicrophoneError }
    }

    func testTheTestToneHasTheAskedLengthLoudnessAndPitch() throws {
        devices.sampleRate = 16000
        try open().playTone(seconds: 0.5, amplitude: 8000)
        let tone = events.flatMap(samples)
        XCTAssertGreaterThan(events.count, 1)
        XCTAssertEqual(tone.count, 8000)
        XCTAssertEqual(tone.max(), 8000)
        XCTAssertEqual(tone.min(), -8000)
        XCTAssertEqual(zip(tone, tone.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count, 220, accuracy: 1)
    }

    func testTheDefaultOrTheChosenMicrophoneIsOpened() throws {
        XCTAssertEqual(try open().uniqueID, "a")
        XCTAssertEqual(try open("b").uniqueID, "b")
        XCTAssertEqual(devices.opened.map(\.uniqueID), ["a", "b"])
    }

    func testAMissingMicrophoneAndADeniedPermissionAreDifferentErrors() {
        XCTAssertEqual(error("missing"), .unavailable)
        devices.isMicrophoneDenied = true
        XCTAssertEqual(error("a"), .denied)
        devices.isMicrophoneDenied = false
        devices.microphones = []
        XCTAssertEqual(error(nil), .unavailable)
        XCTAssertEqual(devices.opened.count, 0)
    }

    func testAnUnpluggedMicrophoneSaysSoOnceAndIsSilentAfterwards() throws {
        let microphone = try open("a")
        devices.unplug("a")
        XCTAssertEqual(events, [.lost])
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["b"])
        microphone.playTone(seconds: 0.1)
        devices.unplug("a")
        XCTAssertEqual(events, [.lost])
    }

    func testOnlyAMicrophoneThatFollowsTheDefaultHearsAboutANewDefault() throws {
        _ = try open("a")
        devices.makeDefault("b")
        XCTAssertEqual(events, [])
        _ = try open()
        devices.makeDefault("a")
        XCTAssertEqual(events, [.routeChanged])
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, "a")
    }

    func testNothingArrivesAfterStop() throws {
        let microphone = try open()
        microphone.stop()
        XCTAssertTrue(microphone.isStopped)
        microphone.playTone(seconds: 0.1)
        devices.makeDefault("b")
        devices.unplug("a")
        XCTAssertEqual(events, [])
    }

    func testDeviceChangesAreObservedUntilCancelled() {
        var changes = 0
        let observation = devices.observeChanges(on: .main) { changes += 1 }
        devices.makeDefault("b")
        devices.unplug("a")
        XCTAssertEqual(changes, 2)
        observation.cancel()
        devices.unplug("b")
        XCTAssertEqual(changes, 2)
    }

    func testTheLoudestSampleIsReportedFortyTimesASecondAtEveryRate() {
        func bytes(_ samples: [Int16]) -> [UInt8] { samples.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] } }
        for rate in [16000, 44100, 48000] {
            var meter = PlatformMicrophoneMeter(sampleRate: rate), levels: [Float] = []
            var first = [Int16](repeating: 0, count: rate / 40 - 1)
            (first[3], first[7]) = (-2000, 1000)
            meter.add(bytes(first)) { levels.append($0) }
            XCTAssertEqual(levels, [])
            meter.add(bytes([0] + [Int16](repeating: 400, count: rate / 40))) { levels.append($0) }
            XCTAssertEqual(levels, [0.5, 0.1], "\(rate)")
        }
        var meter = PlatformMicrophoneMeter(sampleRate: 48000), levels: [Float] = []
        meter.add(bytes([Int16](repeating: .min, count: 1200)) + [1]) { levels.append($0) }
        XCTAssertEqual(levels, [Float(Int16.max) / 4000])
    }
}
