import Foundation
import PlatformServices
import XCTest

final class DesktopAudioTests: XCTestCase {
    private final class Device: DesktopSoundDevice {
        var isLive = true
        var runs = true
        var calls: [String] = []
        var duringOpen: (() -> Void)?
        private(set) var wants: () -> Bool = { false }

        func open(_ wants: @escaping () -> Bool) -> Bool {
            self.wants = wants
            calls.append("open")
            duringOpen?()
            return true
        }

        func run(_ source: PlatformPCMSource) -> Bool {
            calls.append("run")
            return runs && isLive
        }

        func fill(from source: PlatformPCMSource) {
            var bytes = [UInt8](repeating: 0, count: 4)
            _ = source.render(into: &bytes, count: 4)
            calls.append("fill")
        }

        func interrupt() { calls.append("interrupt") }
        func pause() { calls.append("pause") }

        func reset(_ reposition: () -> Void) {
            calls.append("flush")
            reposition()
        }

        func setSpeed(_ speed: Double) { calls.append("speed \(speed)") }
        func setVolume(_ gain: Float) { calls.append("gain \(gain)") }
        func close() { calls.append("close") }
    }

    private final class Audio: DesktopAudio {
        var next: DesktopSoundDevice?
        override func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? { next }
    }

    private final class Source: PlatformPCMSource {
        var inside: (() -> Void)?
        func render(into bytes: inout [UInt8], count: Int) -> Int {
            inside?()
            return count
        }
    }

    private let device = Device()
    private let source = Source()
    private var connections: [() -> Void] = []
    private var ended = 0
    private var refusesWatch = false

    private func audio() -> Audio {
        let audio = Audio(watch: { [unowned self] changed in
            guard !refusesWatch else { return nil }
            connections.append(changed)
            return PlatformBlockObservation { [unowned self] in ended += 1 }
        })
        audio.next = device
        return audio
    }

    private func output(_ audio: DesktopAudio) throws -> PlatformPCMOutput {
        try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 48_000, channels: 2), speed: 1.5, gain: 0.5, source: source))
    }

    func testOnlyAFormatThatEveryDriverPlaysGetsADevice() {
        for (rate, channels, plays) in [(3999, 2, false), (4000, 1, true), (192_000, 2, true), (192_001, 2, false), (48_000, 0, false), (48_000, 3, false)] {
            XCTAssertEqual(audio().makeOutput(PlatformPCMFormat(sampleRate: rate, channels: channels), speed: 1, gain: 1, source: source) != nil, plays, "\(rate) \(channels)")
        }
        let silent = audio()
        silent.next = nil
        XCTAssertNil(silent.makeOutput(PlatformPCMFormat(sampleRate: 48_000, channels: 2), speed: 1, gain: 1, source: source))
    }

    func testAnOutputGoesThroughItsLifeOnce() throws {
        let output = try output(audio())
        output.setSpeed(2)
        output.stop()
        XCTAssertFalse(output.isRunning)
        XCTAssertFalse(device.wants())
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)
        XCTAssertTrue(device.wants())
        output.setVolume(1)
        output.stop()
        output.stop()
        XCTAssertFalse(device.wants())
        XCTAssertTrue(output.start())
        output.close()
        output.close()
        XCTAssertFalse(output.start())
        XCTAssertFalse(device.wants())
        XCTAssertEqual(device.calls, ["open", "speed 2.0", "gain 0.5", "run", "fill", "gain 1.0", "interrupt", "pause", "run", "interrupt", "close"])
    }

    func testALostDeviceIsToldOnceAndNeverStartedAgain() throws {
        let audio = audio()
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        audio.observeDefaultOutput { told += 100 }?.cancel()
        let output = try output(audio)
        XCTAssertTrue(output.start())
        device.isLive = false
        XCTAssertFalse(output.isRunning)
        XCTAssertFalse(device.wants())
        XCTAssertFalse(device.wants())
        XCTAssertEqual(told, 1)
        device.isLive = true
        XCTAssertFalse(output.start())
        XCTAssertFalse(output.isRunning)
        output.reset {}
        output.stop()
        XCTAssertEqual(device.calls.suffix(2), ["run", "fill"])
        output.close()
        XCTAssertEqual(device.calls.last, "close")
        XCTAssertEqual(told, 1)
        watching?.cancel()
    }

    func testADeviceLostDuringAPauseIsToldWithTheNextStart() throws {
        let audio = audio()
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        let output = try output(audio)
        XCTAssertTrue(output.start())
        output.stop()
        device.isLive = false
        output.reset {}
        XCTAssertEqual(told, 0)
        XCTAssertFalse(output.start())
        XCTAssertEqual(told, 1)
        watching?.cancel()
    }

    func testADeviceThatOnlyRefusesToRunMayBeStartedLater() throws {
        let audio = audio()
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        let output = try output(audio)
        device.runs = false
        XCTAssertFalse(output.start())
        XCTAssertFalse(output.isRunning)
        device.runs = true
        XCTAssertTrue(output.start())
        XCTAssertEqual(told, 0)
        watching?.cancel()
    }

    func testAnOutputClosedWhileItsDeviceOpensClosesItAndDoesNotRun() throws {
        let output = try output(audio())
        device.duringOpen = output.close
        XCTAssertFalse(output.start())
        XCTAssertFalse(device.calls.contains("run"))
        XCTAssertEqual(device.calls.last, "close")
    }

    func testAnOutputClosedByItsOwnSourceIsClosedWithoutWaitingForItself() throws {
        let output = try output(audio())
        XCTAssertTrue(output.start())
        source.inside = output.close
        let done = expectation(description: "closed")
        DispatchQueue.global().async { [device] in
            XCTAssertTrue(device.wants())
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertFalse(output.isRunning)
        XCTAssertEqual(device.calls.suffix(3), ["interrupt", "close", "fill"])
    }

    func testAnUnusedOutputClosesItsDevice() throws {
        _ = try output(audio())
        XCTAssertEqual(device.calls.last, "close")
    }

    func testASeekRepositionsOnceWhateverTheOutputDoes() throws {
        let output = try output(audio())
        var repositions = 0
        output.reset { repositions += 1 }
        XCTAssertTrue(output.start())
        output.reset { repositions += 1 }
        output.close()
        output.reset { repositions += 1 }
        XCTAssertEqual(repositions, 3)
        XCTAssertEqual(device.calls.filter { $0 == "flush" }.count, 1)
    }

    func testAWatchThatCouldNotBeMadeComesWithTheNextOutput() throws {
        let audio = audio()
        refusesWatch = true
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        XCTAssertTrue(connections.isEmpty)
        refusesWatch = false
        let output = try output(audio)
        XCTAssertTrue(output.start())
        XCTAssertEqual(connections.count, 1)
        connections.first?()
        XCTAssertEqual(told, 1)
        output.stop()
        XCTAssertTrue(output.start())
        XCTAssertEqual(connections.count, 1)
        XCTAssertEqual(ended, 0)
        watching?.cancel()
        XCTAssertEqual(ended, 1)
        let second = Device()
        audio.next = second
        XCTAssertTrue(try self.output(audio).start())
        XCTAssertEqual(connections.count, 1)
    }

    func testConcurrentStartsOpenTheDeviceOnceAndNotifyOnce() throws {
        final class BlockingDevice: DesktopSoundDevice {
            private let lock = NSLock()
            private let entered = DispatchSemaphore(value: 0)
            private let release = DispatchSemaphore(value: 0)
            private(set) var openCount = 0
            private(set) var openStreams = 0

            var isLive: Bool { true }

            func waitUntilEntered() -> Bool {
                entered.wait(timeout: .now() + 5) == .success
            }

            func allowReturn() {
                release.signal()
            }

            func open(_ wants: @escaping () -> Bool) -> Bool {
                let isFirst: Bool = lock.withLock {
                    openCount += 1
                    openStreams += 1
                    return openCount == 1
                }
                if isFirst {
                    entered.signal()
                    _ = release.wait(timeout: .now() + 5)
                }
                return true
            }

            func run(_ source: PlatformPCMSource) -> Bool { true }
            func fill(from source: PlatformPCMSource) {}
            func interrupt() {}
            func pause() {}
            func reset(_ reposition: () -> Void) { reposition() }
            func setSpeed(_ speed: Double) {}
            func setVolume(_ gain: Float) {}

            func close() {
                lock.withLock {
                    if openStreams > 0 { openStreams -= 1 }
                }
            }
        }

        final class StartResults {
            private let lock = NSLock()
            private var values: [Bool] = []

            func append(_ value: Bool) {
                lock.withLock { values.append(value) }
            }

            func all() -> [Bool] {
                lock.withLock { values }
            }
        }

        let watchLock = NSLock()
        var allowWatch = false
        var watchCalls = 0
        let audio = Audio(watch: { _ in
            watchLock.withLock {
                guard allowWatch else { return nil }
                watchCalls += 1
                return PlatformBlockObservation {}
            }
        })
        let blocking = BlockingDevice()
        audio.next = blocking
        let watching = audio.observeDefaultOutput {}
        watchLock.withLock { allowWatch = true }
        let output = try output(audio)

        let group = DispatchGroup()
        let secondStarting = DispatchSemaphore(value: 0)
        let results = StartResults()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            results.append(output.start())
            group.leave()
        }

        XCTAssertTrue(blocking.waitUntilEntered())

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            secondStarting.signal()
            results.append(output.start())
            group.leave()
        }

        XCTAssertEqual(secondStarting.wait(timeout: .now() + 5), .success)
        Thread.sleep(forTimeInterval: 0.05)
        blocking.allowReturn()

        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(results.all(), [true, true])
        XCTAssertEqual(blocking.openCount, 1)
        XCTAssertEqual(watchLock.withLock { watchCalls }, 1)

        output.close()
        XCTAssertEqual(blocking.openStreams, 0)
        watching?.cancel()
    }
}
