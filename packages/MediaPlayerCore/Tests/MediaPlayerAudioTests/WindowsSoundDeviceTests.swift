import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import MediaPlayerAudio

final class WindowsSoundDeviceTests: XCTestCase {
    private final class Device {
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

    private final class Host: WindowsNativeSound {
        private let lock = NSLock()
        private var opened: [Device] = []
        var devices: [Device] { lock.withLock { opened } }

        func open(_ rate: Int, _ channels: Int) -> UInt32 {
            lock.withLock {
                opened.append(Device())
                return UInt32(opened.count)
            }
        }

        private func device(_ stream: UInt32) -> Device { devices[Int(stream) - 1] }

        func prepare(_ stream: UInt32) -> Bool { device(stream).prepareToStart() }
        func need(_ stream: UInt32, _ speed: Double, _ gain: Float) -> Int { 3528 }
        func write(_ stream: UInt32, _ bytes: [UInt8], _ count: Int) -> Bool { device(stream).write(bytes, count: count) }
        func reset(_ stream: UInt32) {}
        func interrupt(_ stream: UInt32) { device(stream).interrupt() }
        func close(_ stream: UInt32) { device(stream).close() }
        func watch(_ id: UInt32, _ changed: SoundWants) -> Bool { true }
        func unwatch(_ id: UInt32) {}
    }

    func testTheSoundComesBackWhenTheDeviceFailsAndStaysTheDefaultOne() throws {
        let host = Host(), previous = Platform.current
        Platform.install(Platform.headless(audio: WindowsAudio(native: host)))
        defer { Platform.install(previous) }
        let renderer = MediaPlayerAudioRenderer(baseRate: 1, volume: 1, updatedRate: {})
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
