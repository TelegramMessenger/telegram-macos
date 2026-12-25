import Dispatch
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsAudioTests: XCTestCase {
    private final class FakeOutputDevice: WindowsAudioOutputDevice {
        let bufferFrames: Int
        private let condition = NSCondition()
        private var startSucceeds = true
        private var writeSucceeds = true
        private var interrupted = false
        private var writeBlocks = false
        private var allowedWrites = 0
        private(set) var writtenChunks: [[UInt8]] = []
        private(set) var prepareCount = 0
        private(set) var interruptCount = 0
        private(set) var closeCount = 0
        private(set) var lateWrites = 0
        var closeTakes: TimeInterval = 0
        private var writeCallback: (([UInt8]) -> Void)?

        var onWrite: (([UInt8]) -> Void)? {
            get { withLock { writeCallback } }
            set { withLock { writeCallback = newValue } }
        }

        init(bufferFrames: Int = 441) {
            self.bufferFrames = bufferFrames
        }

        private func withLock<T>(_ body: () -> T) -> T {
            condition.lock()
            defer { condition.unlock() }
            return body()
        }

        func setStartSucceeds(_ value: Bool) { withLock { startSucceeds = value } }
        func setWriteSucceeds(_ value: Bool) { withLock { writeSucceeds = value } }
        func setWriteBlocks(_ value: Bool) { withLock { writeBlocks = value } }

        func allowWrites(_ count: Int) {
            withLock {
                allowedWrites += count
                condition.broadcast()
            }
        }

        var chunks: [[UInt8]] { withLock { writtenChunks } }
        var closes: Int { withLock { closeCount } }
        var interrupts: Int { withLock { interruptCount } }
        var prepares: Int { withLock { prepareCount } }

        func prepareToStart() -> Bool {
            withLock {
                prepareCount += 1
                interrupted = false
                allowedWrites = 0
                return startSucceeds
            }
        }

        func write(_ bytes: [UInt8], count: Int) -> Bool {
            let (ok, callback) = withLock { () -> (Bool, (([UInt8]) -> Void)?) in
                if closeCount > 0 { lateWrites += 1 }
                if writeBlocks {
                    while !interrupted && allowedWrites == 0 {
                        condition.wait()
                    }
                    guard !interrupted else { return (false, nil) }
                    allowedWrites -= 1
                }
                guard !interrupted, writeSucceeds else { return (false, nil) }
                let slice = Array(bytes.prefix(count))
                writtenChunks.append(slice)
                return (true, writeCallback)
            }
            if ok, let callback {
                callback(Array(bytes.prefix(count)))
            }
            return ok
        }

        func interrupt() {
            withLock {
                interruptCount += 1
                interrupted = true
                condition.broadcast()
            }
        }

        func close() {
            Thread.sleep(forTimeInterval: closeTakes)
            withLock {
                closeCount += 1
                interrupted = true
                condition.broadcast()
            }
        }
    }

    private final class FakeDefaultSource: WindowsAudioDefaultSource {
        private let lock = NSLock()
        private var identifier: String?
        private var handlers: [Int: () -> Void] = [:]
        private var nextID = 0
        private(set) var cancelledCount = 0

        init(identifier: String?) {
            self.identifier = identifier
        }

        func setIdentifier(_ next: String?) {
            lock.withLock { identifier = next }
        }

        func defaultOutputIdentifier() -> String? {
            lock.withLock { identifier }
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation? {
            let id = lock.withLock { () -> Int in
                nextID += 1
                handlers[nextID] = handler
                return nextID
            }
            return PlatformBlockObservation { [weak self] in
                self?.lock.withLock {
                    self?.handlers[id] = nil
                    self?.cancelledCount += 1
                }
            }
        }

        func emitRawChange() {
            let current = lock.withLock { Array(handlers.values) }
            for handler in current { handler() }
        }

        var cancellations: Int { lock.withLock { cancelledCount } }
    }

    private final class FakeAudioHost: WindowsAudioHost {
        private let lock = NSLock()
        var now = 10.0
        var openSucceeds = true
        var bufferFrames = 441
        var openedFormats: [PlatformPCMFormat] = []
        var openedDevices: [FakeOutputDevice] = []
        let defaultSource: FakeDefaultSource?

        init(defaultSource: FakeDefaultSource? = FakeDefaultSource(identifier: "{0.0.0.00000000}.{speaker-1}")) {
            self.defaultSource = defaultSource
        }

        func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? {
            lock.withLock {
                openedFormats.append(format)
                guard openSucceeds else { return nil }
                let device = FakeOutputDevice(bufferFrames: bufferFrames)
                openedDevices.append(device)
                return device
            }
        }

        func monotonicTime() -> Double {
            lock.withLock { now }
        }

        func advance(_ delta: Double) {
            lock.withLock { now += delta }
        }

        var defaultOutputSource: WindowsAudioDefaultSource? { defaultSource }
    }

    private final class SinePCMSource: PlatformPCMSource {
        let sampleRate: Int
        let channels: Int
        let frequency: Double
        let amplitude: Double
        private let lock = NSLock()
        private var frameIndex = 0
        private var renderedCalls = 0
        var onRender: (() -> Void)?

        init(sampleRate: Int = 44100, channels: Int = 2, frequency: Double = 440, amplitude: Double = 20000) {
            self.sampleRate = sampleRate
            self.channels = channels
            self.frequency = frequency
            self.amplitude = amplitude
        }

        var framesConsumed: Int { lock.withLock { frameIndex } }
        var calls: Int { lock.withLock { renderedCalls } }

        func resetIndex() { lock.withLock { frameIndex = 0 } }

        func render(into bytes: inout [UInt8], count: Int) -> Int {
            let bytesPerFrame = channels * 2
            let frames = min(count, bytes.count) / bytesPerFrame
            let callback: (() -> Void)? = lock.withLock {
                renderedCalls += 1
                var offset = 0
                for _ in 0 ..< frames {
                    let phase = 2.0 * Double.pi * frequency * Double(frameIndex) / Double(sampleRate)
                    let value = Int16(clamping: Int32((sin(phase) * amplitude).rounded()))
                    let encoded = UInt16(bitPattern: value)
                    for _ in 0 ..< channels {
                        bytes[offset] = UInt8(truncatingIfNeeded: encoded)
                        bytes[offset + 1] = UInt8(truncatingIfNeeded: encoded >> 8)
                        offset += 2
                    }
                    frameIndex += 1
                }
                return onRender
            }
            callback?()
            return frames * bytesPerFrame
        }
    }

    private final class RampPCMSource: PlatformPCMSource {
        private let lock = NSLock()
        private var nextSample: Int16 = 100
        private var renderedBytes = 0

        var totalBytes: Int { lock.withLock { renderedBytes } }

        func reset(to value: Int16) { lock.withLock { nextSample = value } }

        func render(into bytes: inout [UInt8], count: Int) -> Int {
            let limit = min(count, bytes.count) & ~1
            lock.withLock {
                var offset = 0
                while offset < limit {
                    let encoded = UInt16(bitPattern: nextSample)
                    bytes[offset] = UInt8(truncatingIfNeeded: encoded)
                    bytes[offset + 1] = UInt8(truncatingIfNeeded: encoded >> 8)
                    nextSample = nextSample < 30000 ? nextSample + 1 : 100
                    offset += 2
                }
                renderedBytes += limit
            }
            return limit
        }
    }

    private func decodeInt16(_ bytes: [UInt8]) -> [Int16] {
        stride(from: 0, to: bytes.count & ~1, by: 2).map {
            Int16(bitPattern: UInt16(bytes[$0]) | (UInt16(bytes[$0 + 1]) << 8))
        }
    }

    private func estimateFrequencyHz(mono samples: [Int16], sampleRate: Int) -> Double {
        var crossings = 0
        for i in 1 ..< samples.count {
            if samples[i - 1] <= 0 && samples[i] > 0 {
                crossings += 1
            }
        }
        return Double(crossings) * Double(sampleRate) / Double(samples.count)
    }

    func testInvalidFormatsAndOpenFailureReturnNil() {
        let host = FakeAudioHost()
        let audio = WindowsAudio(host: host)
        let source = RampPCMSource()
        XCTAssertNil(audio.makeOutput(PlatformPCMFormat(sampleRate: 0, channels: 2), speed: 1, gain: 1, source: source))
        XCTAssertNil(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 0), speed: 1, gain: 1, source: source))
        XCTAssertNil(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 3), speed: 1, gain: 1, source: source))
        XCTAssertTrue(host.openedFormats.isEmpty)

        host.openSucceeds = false
        XCTAssertNil(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        XCTAssertEqual(host.openedFormats, [PlatformPCMFormat(sampleRate: 44100, channels: 2)])
    }

    func testClocksTrackMonotonicHostTime() {
        let host = FakeAudioHost()
        let audio = WindowsAudio(host: host)
        let outputClock = audio.makeOutputClock()
        let hostClock = audio.makeHostClock()

        XCTAssertTrue(outputClock.setRate(1.5, anchoredAt: 4.0))
        XCTAssertTrue(hostClock.setRate(1.0, anchoredAt: 0.0))
        host.advance(2.0)
        XCTAssertEqual(outputClock.seconds, 7.0, accuracy: 0.0001)
        XCTAssertEqual(hostClock.seconds, 2.0, accuracy: 0.0001)
        XCTAssertTrue(outputClock.setRate(0.0))
        host.advance(5.0)
        XCTAssertEqual(outputClock.seconds, 7.0, accuracy: 0.0001)
    }

    func testDefaultOutputObserverDeduplicatesIdenticalIDsAndStopsOnCancel() {
        let source = FakeDefaultSource(identifier: "{speaker-a}")
        let host = FakeAudioHost(defaultSource: source)
        let audio = WindowsAudio(host: host)

        var notifications = 0
        let observation = audio.observeDefaultOutput { notifications += 1 }
        XCTAssertNotNil(observation)

        source.emitRawChange()
        XCTAssertEqual(notifications, 0)

        source.setIdentifier("{headphones-b}")
        source.emitRawChange()
        XCTAssertEqual(notifications, 1)

        source.emitRawChange()
        XCTAssertEqual(notifications, 1)

        source.setIdentifier(nil)
        source.emitRawChange()
        XCTAssertEqual(notifications, 2)

        observation?.cancel()
        XCTAssertEqual(source.cancellations, 1)

        source.setIdentifier("{speaker-c}")
        source.emitRawChange()
        XCTAssertEqual(notifications, 2)
    }

    func testStartStopRestartAndIdempotentClose() throws {
        let host = FakeAudioHost()
        host.bufferFrames = 256
        let audio = WindowsAudio(host: host)
        let source = RampPCMSource()
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteBlocks(true)

        let firstChunk = expectation(description: "first chunk written")
        device.onWrite = { _ in
            device.onWrite = nil
            firstChunk.fulfill()
        }

        XCTAssertFalse(output.isRunning)
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)
        device.allowWrites(1)
        wait(for: [firstChunk], timeout: 4)
        XCTAssertEqual(device.chunks.count, 1)
        XCTAssertEqual(device.chunks[0].count, 256 * 4)

        output.stop()
        XCTAssertFalse(output.isRunning)
        XCTAssertEqual(device.closes, 0)
        let callsAfterStop = source.totalBytes
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(source.totalBytes, callsAfterStop)

        let secondChunk = expectation(description: "restarted chunk written")
        device.onWrite = { _ in
            device.onWrite = nil
            secondChunk.fulfill()
        }
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)
        device.allowWrites(1)
        wait(for: [secondChunk], timeout: 4)
        XCTAssertEqual(device.chunks.count, 2)

        output.close()
        output.close()
        XCTAssertFalse(output.isRunning)
        XCTAssertFalse(output.start())
        XCTAssertEqual(device.closes, 1)
    }

    func testResetFlushesDeviceAndRunsRepositionBeforeResuming() throws {
        let host = FakeAudioHost()
        host.bufferFrames = 128
        let audio = WindowsAudio(host: host)
        let source = RampPCMSource()
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteBlocks(true)

        let beforeSeek = expectation(description: "before seek")
        device.onWrite = { _ in
            device.onWrite = nil
            beforeSeek.fulfill()
        }
        XCTAssertTrue(output.start())
        device.allowWrites(1)
        wait(for: [beforeSeek], timeout: 4)

        var repositioned = false
        let afterSeek = expectation(description: "after seek")
        var postSeekBytes: [UInt8] = []
        output.reset {
            repositioned = true
            source.reset(to: 12000)
            device.onWrite = { bytes in
                postSeekBytes = bytes
                device.onWrite = nil
                afterSeek.fulfill()
            }
        }
        XCTAssertTrue(repositioned)
        XCTAssertTrue(output.isRunning)
        XCTAssertGreaterThanOrEqual(device.interrupts, 1)

        device.allowWrites(1)
        wait(for: [afterSeek], timeout: 4)
        XCTAssertEqual(decodeInt16(postSeekBytes).first, 12000)
        output.close()
    }

    func testWriteFailureStopsOutputCleanly() throws {
        let host = FakeAudioHost()
        host.bufferFrames = 128
        let audio = WindowsAudio(host: host)
        let source = RampPCMSource()
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteSucceeds(false)

        XCTAssertTrue(output.start())
        let deadline = Date(timeIntervalSinceNow: 2)
        while output.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertFalse(output.isRunning)
        output.close()
    }

    func testAFailedWriteIsToldOnceAndTheDeadDeviceIsNotStartedAgain() throws {
        let host = FakeAudioHost(), audio = WindowsAudio(host: host), told = expectation(description: "told")
        let watching = audio.observeDefaultOutput { told.fulfill() }
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: RampPCMSource()))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteSucceeds(false)
        XCTAssertTrue(output.start())
        wait(for: [told], timeout: 10)
        device.setWriteSucceeds(true)
        XCTAssertFalse(output.start())
        output.close()
        XCTAssertEqual(device.closes, 1)
        watching?.cancel()
    }

    func testASeekLeavesNothingOfAFasterSoundBehind() throws {
        final class Level: PlatformPCMSource {
            var value: UInt8 = 1
            func render(into bytes: inout [UInt8], count: Int) -> Int {
                for index in 0 ..< count { bytes[index] = value }
                return count
            }
        }
        let host = FakeAudioHost(), source = Level()
        let output = try XCTUnwrap(WindowsAudio(host: host).makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 2, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last), limit = Date(timeIntervalSinceNow: 10)
        XCTAssertTrue(output.start())
        while device.chunks.count < 3, Date() < limit { Thread.sleep(forTimeInterval: 0.001) }
        var before = 0
        output.reset { (before, source.value) = (device.chunks.count, 2) }
        while device.chunks.count < before + 3, Date() < limit { Thread.sleep(forTimeInterval: 0.001) }
        output.close()
        XCTAssertEqual(Set(device.chunks.dropFirst(before).prefix(3).joined()), [2])
    }

    func testAPauseASeekAndACloseDuringAWriteAreNotTakenForAFailure() throws {
        let host = FakeAudioHost(), audio = WindowsAudio(host: host), source = RampPCMSource()
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteBlocks(true)
        for step in 1 ... 20 {
            let before = source.totalBytes
            guard output.start() else { return XCTFail("the sound doesn't start, step \(step)") }
            let limit = Date(timeIntervalSinceNow: 10)
            while source.totalBytes == before, Date() < limit { Thread.sleep(forTimeInterval: 0.001) }
            output.reset {}
            guard output.isRunning else { return XCTFail("the sound stops with a seek, step \(step)") }
            output.stop()
            XCTAssertFalse(output.isRunning)
        }
        XCTAssertTrue(output.start())
        output.close()
        XCTAssertEqual(told, 0)
        watching?.cancel()
    }

    func testASeekThatCannotStartTheDeviceAgainIsTold() throws {
        let host = FakeAudioHost(), audio = WindowsAudio(host: host)
        var told = 0
        let watching = audio.observeDefaultOutput { told += 1 }
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: RampPCMSource()))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setWriteBlocks(true)
        XCTAssertTrue(output.start())
        device.setStartSucceeds(false)
        output.reset {}
        XCTAssertFalse(output.isRunning)
        XCTAssertEqual(told, 1)
        output.close()
        watching?.cancel()
    }

    func testGainScalingAndClamping() {
        var bytes: [UInt8] = []
        let input: [Int16] = [0, 1000, -1000, 20000, -20000]
        for sample in input {
            let u = UInt16(bitPattern: sample)
            bytes.append(UInt8(truncatingIfNeeded: u))
            bytes.append(UInt8(truncatingIfNeeded: u >> 8))
        }

        var unity = bytes
        WindowsPCMProcessor.applyGain(1.0, to: &unity, count: unity.count)
        XCTAssertEqual(decodeInt16(unity), input)

        var half = bytes
        WindowsPCMProcessor.applyGain(0.5, to: &half, count: half.count)
        XCTAssertEqual(decodeInt16(half), [0, 500, -500, 10000, -10000])

        var muted = bytes
        WindowsPCMProcessor.applyGain(0.0, to: &muted, count: muted.count)
        XCTAssertEqual(decodeInt16(muted), [0, 0, 0, 0, 0])

        var nanMuted = bytes
        WindowsPCMProcessor.applyGain(.nan, to: &nanMuted, count: nanMuted.count)
        XCTAssertEqual(decodeInt16(nanMuted), [0, 0, 0, 0, 0])

        var boosted = bytes
        WindowsPCMProcessor.applyGain(2.0, to: &boosted, count: boosted.count)
        XCTAssertEqual(decodeInt16(boosted), [0, 2000, -2000, Int16.max, Int16.min])
    }

    func testTimeStretcherPreservesPitchAndMatchesPlaybackRate() {
        let format = PlatformPCMFormat(sampleRate: 44100, channels: 2)
        for speed in [0.5, 1.5, 2.0] {
            let source = SinePCMSource(sampleRate: format.sampleRate, channels: format.channels, frequency: 440, amplitude: 18000)
            let processor = WindowsPCMProcessor(format: format)
            let chunkFrames = 882
            let chunkBytes = chunkFrames * format.bytesPerFrame
            var buffer = [UInt8](repeating: 0, count: chunkBytes)
            var monoOutput: [Int16] = []
            let iterations = 40
            for _ in 0 ..< iterations {
                processor.render(into: &buffer, count: chunkBytes, speed: speed, gain: 1.0, source: source)
                let decoded = decodeInt16(buffer)
                for i in stride(from: 0, to: decoded.count, by: 2) {
                    monoOutput.append(decoded[i])
                }
            }
            let totalOutputFrames = iterations * chunkFrames
            let expectedConsumed = Double(totalOutputFrames) * speed
            let ratio = Double(source.framesConsumed) / expectedConsumed
            XCTAssertGreaterThan(ratio, 0.94, "speed=\(speed)")
            XCTAssertLessThan(ratio, 1.08, "speed=\(speed)")

            let steady = Array(monoOutput.dropFirst(2000))
            let peak = steady.map { abs(Int($0)) }.max() ?? 0
            XCTAssertGreaterThan(peak, 14000, "speed=\(speed)")
            XCTAssertLessThanOrEqual(peak, 22000, "speed=\(speed)")

            let hz = estimateFrequencyHz(mono: steady, sampleRate: format.sampleRate)
            XCTAssertEqual(hz, 440.0, accuracy: 25.0, "pitch drift at speed=\(speed)")
        }
    }

    func testProcessorSwitchesCleanlyBetweenStretchedAndUnityPlayback() {
        let format = PlatformPCMFormat(sampleRate: 44100, channels: 2)
        let source = SinePCMSource(sampleRate: format.sampleRate, channels: format.channels, frequency: 440, amplitude: 16000)
        let processor = WindowsPCMProcessor(format: format)
        var buffer = [UInt8](repeating: 0, count: 882 * 4)

        processor.render(into: &buffer, count: buffer.count, speed: 1.5, gain: 1.0, source: source)
        processor.render(into: &buffer, count: buffer.count, speed: 1.0, gain: 1.0, source: source)
        processor.render(into: &buffer, count: buffer.count, speed: 1.0, gain: 0.5, source: source)

        let peak = decodeInt16(buffer).map { abs(Int($0)) }.max() ?? 0
        XCTAssertGreaterThan(peak, 7000)
        XCTAssertLessThanOrEqual(peak, 9000)
    }

    func testMonoStretchingExtremeSpeedsAndSilence() {
        XCTAssertEqual(WindowsPCMProcessor.sanitizeSpeed(.nan), 1.0)
        XCTAssertEqual(WindowsPCMProcessor.sanitizeSpeed(-2.0), 1.0)
        XCTAssertEqual(WindowsPCMProcessor.sanitizeSpeed(0.0), 1.0)
        XCTAssertEqual(WindowsPCMProcessor.sanitizeSpeed(0.05), WindowsPCMProcessor.minimumSpeed)
        XCTAssertEqual(WindowsPCMProcessor.sanitizeSpeed(12.0), WindowsPCMProcessor.maximumSpeed)

        let monoFormat = PlatformPCMFormat(sampleRate: 48000, channels: 1)
        let tone = SinePCMSource(sampleRate: 48000, channels: 1, frequency: 440, amplitude: 18000)
        let processor = WindowsPCMProcessor(format: monoFormat)
        var buffer = [UInt8](repeating: 0, count: 960 * 2)
        var output: [Int16] = []
        for _ in 0 ..< 30 {
            processor.render(into: &buffer, count: buffer.count, speed: 1.5, gain: 1.0, source: tone)
            output.append(contentsOf: decodeInt16(buffer))
        }
        let steady = Array(output.dropFirst(2000))
        XCTAssertEqual(estimateFrequencyHz(mono: steady, sampleRate: 48000), 440.0, accuracy: 25.0)

        processor.reset()
        let silence = SinePCMSource(sampleRate: 48000, channels: 1, frequency: 440, amplitude: 0)
        for _ in 0 ..< 8 {
            processor.render(into: &buffer, count: buffer.count, speed: 1.5, gain: 1.0, source: silence)
            XCTAssertTrue(buffer.allSatisfy { $0 == 0 })
        }
    }

    func testStartFailureCanRetryAndResetWhenStoppedOrClosedRunsReposition() throws {
        let host = FakeAudioHost()
        let audio = WindowsAudio(host: host)
        let source = RampPCMSource()
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.setStartSucceeds(false)
        XCTAssertFalse(output.start())
        XCTAssertFalse(output.isRunning)

        var resets = 0
        output.reset { resets += 1 }
        XCTAssertEqual(resets, 1)
        XCTAssertFalse(output.isRunning)

        device.setStartSucceeds(true)
        device.setWriteBlocks(true)
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)

        output.close()
        output.reset { resets += 1 }
        XCTAssertEqual(resets, 2)
        XCTAssertFalse(output.isRunning)
    }

    func testReentrantCloseInsideRenderCallbackDoesNotDeadlock() throws {
        let host = FakeAudioHost()
        host.bufferFrames = 128
        let pumps = DispatchQueue(label: "pumps"), audio = WindowsAudio(host: host, pumpQueue: pumps)
        let source = SinePCMSource(sampleRate: 44100, channels: 2, frequency: 440, amplitude: 1000)
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
        let device = try XCTUnwrap(host.openedDevices.last)

        let closedInRender = expectation(description: "closed in render")
        source.onRender = {
            source.onRender = nil
            output.close()
            closedInRender.fulfill()
        }
        XCTAssertTrue(output.start())
        wait(for: [closedInRender], timeout: 4)
        let deadline = Date(timeIntervalSinceNow: 2)
        while device.closes == 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(device.closes, 1)
        pumps.sync {}
        XCTAssertEqual(device.lateWrites, 0)
        XCTAssertFalse(output.isRunning)
    }

    func testStartAndImmediateReleaseBeforePumpRunsDoesNotHang() throws {
        final class OutputHolder {
            var value: PlatformPCMOutput?
            init(_ value: PlatformPCMOutput) { self.value = value }
        }
        let pumpQueue = DispatchQueue(label: "windows-audio-blocked-pump")
        let gate = DispatchSemaphore(value: 0)
        let blocked = expectation(description: "queue blocked")
        pumpQueue.async {
            blocked.fulfill()
            gate.wait()
        }
        wait(for: [blocked], timeout: 4)

        let host = FakeAudioHost()
        let audio = WindowsAudio(host: host, pumpQueue: pumpQueue)
        let source = SinePCMSource(sampleRate: 44100, channels: 2, frequency: 440, amplitude: 1000)
        let holder = OutputHolder(try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source)))
        let device = try XCTUnwrap(host.openedDevices.last)
        XCTAssertTrue(holder.value?.start() == true)

        let released = expectation(description: "released without hanging")
        DispatchQueue.global().async {
            holder.value = nil
            released.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.03)
        gate.signal()

        wait(for: [released], timeout: 4)
        XCTAssertEqual(device.closes, 1)
        XCTAssertEqual(source.calls, 0)
    }

    func testCloseReturnsOnlyWhenTheDeviceIsClosed() throws {
        let host = FakeAudioHost()
        let audio = WindowsAudio(host: host)
        let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: RampPCMSource()))
        let device = try XCTUnwrap(host.openedDevices.last)
        device.closeTakes = 0.05
        XCTAssertTrue(output.start())
        output.close()
        XCTAssertEqual(device.closes, 1)
    }

    func testRepeatedStartAndImmediateDropClosesEveryDeviceCleanly() throws {
        let host = FakeAudioHost()
        host.bufferFrames = 128
        let audio = WindowsAudio(host: host)
        let source = SinePCMSource(sampleRate: 44100, channels: 2, frequency: 440, amplitude: 1000)
        for _ in 0 ..< 40 {
            let output = try XCTUnwrap(audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1, gain: 1, source: source))
            XCTAssertTrue(output.start())
        }
        XCTAssertEqual(host.openedDevices.count, 40)
        XCTAssertTrue(host.openedDevices.allSatisfy { $0.closes == 1 })
    }

    #if os(Windows)
    func testLiveWindowsAudioClockObserverAndPlayback() {
        let audio = WindowsAudio()
        let clock = audio.makeHostClock()
        XCTAssertTrue(clock.setRate(1.0, anchoredAt: 0))
        Thread.sleep(forTimeInterval: 0.03)
        XCTAssertGreaterThan(clock.seconds, 0.01)

        let observation = audio.observeDefaultOutput {}
        observation?.cancel()

        let silentSource = SinePCMSource(sampleRate: 44100, channels: 2, frequency: 440, amplitude: 0)
        if let output = audio.makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 2), speed: 1.0, gain: 0.0, source: silentSource) {
            XCTAssertTrue(output.start())
            XCTAssertTrue(output.isRunning)
            let deadline = Date(timeIntervalSinceNow: 1.0)
            while silentSource.calls == 0 && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            XCTAssertGreaterThan(silentSource.calls, 0)
            output.setSpeed(1.5)
            output.setVolume(0.0)
            output.reset {}
            output.stop()
            XCTAssertFalse(output.isRunning)
            output.close()
        }
    }
    #endif
}
