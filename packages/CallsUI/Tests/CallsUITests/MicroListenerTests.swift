import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import XCTest
@testable import CallsUI

final class MicroListenerTests: XCTestCase {
    private let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
    private let device = Promise<PlatformCaptureInput?>()
    private var levels: [Float] = []

    private func listen(_ input: PlatformCaptureInput?) -> MicroListenerContextObject {
        device.set(.single(input))
        let listener = MicroListenerContextObject(queue: .mainQueue(), device: device.get(), devices: devices)
        listener.resume { self.levels.append($0) }
        return listener
    }

    func testTheLevelOfTheChosenMicrophoneIsReported() {
        devices.microphones.insert(HeadlessMicrophoneInput(uniqueID: "other"), at: 0)
        let listener = listen(devices.microphones[1])
        XCTAssertEqual(devices.opened.map(\.uniqueID), ["a"])
        devices.opened[0].playTone(seconds: 0.05, amplitude: 4000)
        XCTAssertEqual(levels, [1, 1])
        listener.stop()
    }

    func testAnUnpluggedMicrophoneReportsSilenceAndIsOpenedAgainWhenItReturns() {
        let first = devices.microphones[0]
        let listener = listen(first)
        devices.opened[0].playTone(seconds: 0.035, amplitude: 4000)
        device.set(.single(first))
        XCTAssertEqual(devices.opened.map(\.isStopped), [false])
        devices.unplug("a")
        XCTAssertEqual(levels, [1, 0])
        device.set(.single(nil))
        XCTAssertEqual(levels, [1, 0])
        devices.microphones = [HeadlessMicrophoneInput(uniqueID: "a")]
        device.set(.single(devices.microphones[0]))
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
        devices.opened[1].playTone(seconds: 0.025, amplitude: 2000)
        XCTAssertEqual(levels, [1, 0, 0.5])
        listener.stop()
    }

    func testAReconnectedMicrophoneReplacesTheOldOne() {
        let listener = listen(devices.microphones[0])
        device.set(.single(HeadlessMicrophoneInput(uniqueID: "a")))
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
        device.set(.single(nil))
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, true])
        XCTAssertEqual(levels, [0, 0])
        listener.stop()
    }

    func testAMicrophoneThatDidNotOpenIsTriedAgainOnTheNextDeviceChange() {
        let input = devices.microphones[0]
        devices.isMicrophoneDenied = true
        let listener = listen(input)
        XCTAssertEqual(devices.opened.count, 0)
        XCTAssertEqual(levels, [])
        devices.isMicrophoneDenied = false
        device.set(.single(input))
        XCTAssertEqual(devices.opened.count, 1)
        listener.stop()
    }

    func testStoppingIsSilentAndFollowsNoMoreDevices() {
        let listener = listen(devices.microphones[0])
        listener.stop()
        XCTAssertEqual(devices.opened.map(\.isStopped), [true])
        device.set(.single(HeadlessMicrophoneInput(uniqueID: "a")))
        XCTAssertEqual(devices.opened.count, 1)
        XCTAssertEqual(levels, [])
        listener.resume { self.levels.append($0) }
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
    }

    func testReleasingTheListenerStopsTheMicrophone() {
        var listener: MicroListenerContextObject? = listen(devices.microphones[0])
        XCTAssertNotNil(listener)
        listener = nil
        XCTAssertEqual(devices.opened.map(\.isStopped), [true])
    }

    func testOnlyTheChosenConnectedMicrophoneIsHeardAndOnlyWithPermission() {
        let chosen = HeadlessMicrophoneInput(uniqueID: "chosen"), other = HeadlessMicrophoneInput(uniqueID: "other")
        func input(_ inputs: [PlatformCaptureInput], _ permission: Bool) -> PlatformCaptureInput? {
            MicroListenerContextObject.input("chosen", in: IODevices(camera: [], audioInput: inputs, audioOutput: [], loading: false), permission: permission)
        }
        XCTAssertTrue(input([other, chosen], true) === chosen)
        XCTAssertNil(input([other, chosen], false))
        XCTAssertNil(input([other], true))
        XCTAssertNil(input([HeadlessMicrophoneInput(uniqueID: "chosen", isConnected: false)], true))
    }
}
