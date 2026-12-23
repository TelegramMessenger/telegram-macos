import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import XCTest
@testable import CallsUI

private final class TestInput: PlatformCaptureInput {
    let uniqueID: String
    let localizedName = "Test Microphone"
    let isConnected: Bool
    let isSuspended = false, capturesVideo = false, capturesMuxedMedia = false

    init(_ uniqueID: String, isConnected: Bool = true) { (self.uniqueID, self.isConnected) = (uniqueID, isConnected) }
}

private final class TestMicrophone: PlatformMicrophone {
    let sampleRate: Int
    let receive: ([UInt8]) -> Void
    private(set) var stops = 0

    init(sampleRate: Int, receive: @escaping ([UInt8]) -> Void) { (self.sampleRate, self.receive) = (sampleRate, receive) }
    func stop() { stops += 1 }
}

final class MicroListenerTests: XCTestCase {
    private let device = Promise<PlatformCaptureInput?>()
    private var sampleRate: Int? = 48000
    private var microphones: [TestMicrophone] = []
    private var levels: [Float] = []

    private func makeListener() -> MicroListenerContextObject {
        MicroListenerContextObject(queue: .mainQueue(), device: device.get()) { [unowned self] queue, receive in
            XCTAssertTrue(queue === DispatchQueue.main)
            guard let sampleRate else { return nil }
            microphones.append(TestMicrophone(sampleRate: sampleRate, receive: receive))
            return microphones.last
        }
    }

    private func bytes(_ samples: [Int16]) -> [UInt8] {
        samples.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
    }

    func testTheLoudestSampleIsReportedFortyTimesASecondAtEveryRate() {
        for rate in [16000, 44100, 48000] {
            (sampleRate, microphones, levels) = (rate, [], [])
            device.set(.single(TestInput("a")))
            let listener = makeListener()
            listener.resume { self.levels.append($0) }
            var samples = [Int16](repeating: 0, count: rate / 40)
            (samples[3], samples[7]) = (-2000, 1000)
            microphones[0].receive(bytes(Array(samples.dropLast())))
            XCTAssertEqual(levels, [], "\(rate)")
            microphones[0].receive(bytes([0] + [Int16](repeating: 400, count: rate / 40)))
            XCTAssertEqual(levels, [0.5, 0.1], "\(rate)")
        }
    }

    func testTheLowestSampleDoesNotOverflow() {
        device.set(.single(TestInput("a")))
        let listener = makeListener()
        listener.resume { self.levels.append($0) }
        microphones[0].receive(bytes([Int16](repeating: .min, count: 1200)) + [1])
        XCTAssertEqual(levels, [Float(Int16.max) / 4000])
    }

    func testALostMicrophoneReportsSilenceAndIsOpenedAgainWhenItReturns() {
        let first = TestInput("a")
        device.set(.single(first))
        let listener = makeListener()
        listener.resume { self.levels.append($0) }
        microphones[0].receive(bytes([Int16](repeating: 4000, count: 1800)))
        device.set(.single(first))
        XCTAssertEqual(microphones.map(\.stops), [0])
        device.set(.single(nil))
        XCTAssertEqual(microphones.map(\.stops), [1])
        XCTAssertEqual(levels, [1, 0])
        microphones[0].receive(bytes([Int16](repeating: 4000, count: 1200)))
        XCTAssertEqual(levels, [1, 0])
        device.set(.single(TestInput("a")))
        XCTAssertEqual(microphones.map(\.stops), [1, 0])
        microphones[1].receive(bytes([Int16](repeating: 2000, count: 1200)))
        XCTAssertEqual(levels, [1, 0, 0.5])
        device.set(.single(TestInput("a")))
        XCTAssertEqual(microphones.map(\.stops), [1, 1, 0])
    }

    func testAMicrophoneThatDidNotOpenIsTriedAgainOnTheNextDeviceChange() {
        let input = TestInput("a")
        sampleRate = nil
        device.set(.single(input))
        let listener = makeListener()
        listener.resume { self.levels.append($0) }
        XCTAssertEqual(levels, [])
        sampleRate = 48000
        device.set(.single(input))
        XCTAssertEqual(microphones.count, 1)
    }

    func testStoppingIsSilentAndFollowsNoMoreDevices() {
        device.set(.single(TestInput("a")))
        let listener = makeListener()
        listener.resume { self.levels.append($0) }
        listener.stop()
        XCTAssertEqual(microphones.map(\.stops), [1])
        device.set(.single(TestInput("b")))
        XCTAssertEqual(microphones.count, 1)
        XCTAssertEqual(levels, [])
        listener.resume { self.levels.append($0) }
        XCTAssertEqual(microphones.map(\.stops), [1, 0])
    }

    func testReleasingTheListenerStopsTheMicrophone() {
        device.set(.single(TestInput("a")))
        var listener: MicroListenerContextObject? = makeListener()
        listener?.resume { self.levels.append($0) }
        listener = nil
        XCTAssertEqual(microphones.map(\.stops), [1])
    }

    func testOnlyTheChosenConnectedMicrophoneIsHeardAndOnlyWithPermission() {
        let chosen = TestInput("chosen")
        func input(_ inputs: [TestInput], _ permission: Bool) -> PlatformCaptureInput? {
            MicroListenerContextObject.input("chosen", in: IODevices(camera: [], audioInput: inputs, audioOutput: [], loading: false), permission: permission)
        }
        XCTAssertTrue(input([TestInput("other"), chosen], true) === chosen)
        XCTAssertNil(input([TestInput("other"), chosen], false))
        XCTAssertNil(input([TestInput("other")], true))
        XCTAssertNil(input([TestInput("chosen", isConnected: false)], true))
    }
}
