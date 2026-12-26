import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import MediaPlayerAudio

final class WindowsSoundDeviceTests: XCTestCase {
    private final class Device: WindowsAudioOutputDevice {
        let bufferFrames = 882
        private let lock = NSLock()
        private var written = 0
        private var isBroken = false
        private var isInterrupted = false
        var writes: Int { lock.withLock { written } }

        func fail() { lock.withLock { isBroken = true } }

        func prepareToStart() -> Bool {
            lock.withLock { isInterrupted = false }
            return true
        }

        func write(_ bytes: [UInt8], count: Int) -> Bool {
            Thread.sleep(forTimeInterval: 0.02)
            return lock.withLock {
                guard !isBroken, !isInterrupted else { return false }
                written += 1
                return true
            }
        }

        func interrupt() { lock.withLock { isInterrupted = true } }
        func close() { interrupt() }
    }

    private final class SameDefaultOutput: WindowsAudioDefaultSource {
        func defaultOutputIdentifier() -> String? { "speakers" }
        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation? { PlatformBlockObservation {} }
    }

    private final class Host: WindowsAudioHost {
        private let lock = NSLock()
        private var opened: [Device] = []
        let defaultOutputSource: WindowsAudioDefaultSource? = SameDefaultOutput()
        var devices: [Device] { lock.withLock { opened } }

        func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? {
            let device = Device()
            lock.withLock { opened.append(device) }
            return device
        }

        func monotonicTime() -> Double { ProcessInfo.processInfo.systemUptime }
    }

    func testTheSoundComesBackWhenTheDeviceFailsAndStaysTheDefaultOne() throws {
        let host = Host(), previous = Platform.current
        Platform.install(Platform.headless(audio: WindowsAudio(host: host)))
        defer { Platform.install(previous) }
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 1, updatedRate: {}, audioPaused: {})
        defer { renderer.stop() }
        renderer.flushBuffers(at: 0) {}
        renderer.start()
        var next = 0
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "frames")) {
            guard next < 600 else { return .finished }
            defer { next += 1 }
            return .frame(PCMAudioChunk(samples: Data(count: 17640), sampleIndex: Int64(next * 4410), startSeconds: Double(next) / 10, endSeconds: Double(next + 1) / 10))
        }
        renderer.setRate(1)
        let limit = Date(timeIntervalSinceNow: 20)
        while host.devices.last?.writes ?? 0 < 5, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        let failed = try XCTUnwrap(host.devices.last), failedAt = renderer.clock.seconds
        failed.fail()
        while host.devices.last.map({ $0 === failed || $0.writes < 5 }) ?? true, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertGreaterThan(renderer.clock.seconds, failedAt)
        XCTAssertEqual(host.devices.count, 2)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.devices.last).writes, 5)
    }
}
