import PlatformLinux
import PlatformServices
import XCTest

final class LinuxAudioTests: XCTestCase {
    private final class Engine {
        let lock = NSLock()
        var served = true
        var answer: Int32 = 0
        var watchAnswer: Int32 = 0
        var list = ""
        var calls: [String] = []
        var wants: [UInt32: LinuxNativeSound.Wants] = [:]
        var asked: [UInt32: Int] = [:]
        var heard: [UInt32: [UInt8]] = [:]
        var corked: [UInt32: Bool] = [:]
        var gains: [UInt32: [Float]] = [:]
        var speeds: [UInt32: [Double]] = [:]
        var states: [UInt32: Int32] = [:]
        var closed: [UInt32] = []
        var changed: [UInt32: LinuxNativeSound.Wants] = [:]
        var unwatched: [UInt32] = []
        var watchGate: DispatchSemaphore?
        var watched = 0
        var diesAtOnce = false

        func native() -> LinuxNativeSound {
            LinuxNativeSound(served: { self.served }, open: { id, rate, channels, wants in
                self.lock.withLock {
                    self.calls.append("open \(rate) \(channels)")
                    Thread.current.threadDictionary["output"] = id
                    if self.answer == 0 { (self.wants[id], self.corked[id]) = (wants, true) }
                    if self.diesAtOnce { self.states[id] = 1 }
                }
                return self.answer
            }, need: { id in
                self.lock.withLock { self.asked[id, default: 0] }
            }, put: { id, bytes, count in
                self.lock.withLock {
                    self.heard[id, default: []] += bytes[0 ..< count]
                    self.asked[id, default: 0] -= count
                    return self.states[id, default: 0] == 0 ? count : -1
                }
            }, run: { id, running in
                self.lock.withLock {
                    self.calls.append("run \(running)")
                    self.corked[id] = !running
                }
            }, flush: { id in
                self.lock.withLock {
                    self.calls.append("flush")
                    (self.asked[id], self.heard[id]) = (0, [])
                }
            }, gain: { id, gain in
                self.lock.withLock { self.gains[id, default: []].append(gain) }
            }, speed: { id, speed in
                self.lock.withLock { self.speeds[id, default: []].append(speed) }
            }, state: { id in
                self.lock.withLock { self.states[id, default: 0] }
            }, played: { _ in 0 }, close: { id in
                self.lock.withLock {
                    self.calls.append("close")
                    self.closed.append(id)
                }
            }, watch: { id, changed in
                self.watchGate?.wait()
                return self.lock.withLock { () -> Int32 in
                    self.watched += 1
                    if self.watchAnswer == 0 { self.changed[id] = changed }
                    return self.watchAnswer
                }
            }, unwatch: { id in
                self.lock.withLock { self.unwatched.append(id) }
            }, devices: { names in
                let bytes = Array(self.list.utf8)
                names.replaceSubrange(0 ..< bytes.count, with: bytes)
                return bytes.count
            })
        }

        func ask(_ id: UInt32, _ count: Int) {
            let wants = lock.withLock { () -> LinuxNativeSound.Wants? in
                asked[id, default: 0] += count
                return self.wants[id]
            }
            wants?(id)
        }

        func waitForWatch() -> UInt32? {
            for _ in 0 ..< 500 {
                if let id = lock.withLock({ changed.keys.first }) { return id }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return nil
        }

        func ids() -> [UInt32] { lock.withLock { wants.keys.sorted() } }
    }

    private final class Counter: PlatformPCMSource {
        let lock = NSLock()
        var next: UInt8 = 0
        var counts: [Int] = []
        var inside: (() -> Void)?
        var count: Int { lock.withLock { counts.count } }

        func render(into bytes: inout [UInt8], count: Int) -> Int {
            inside?()
            lock.withLock {
                counts.append(count)
                for index in 0 ..< count {
                    bytes[index] = next
                    next &+= 1
                }
            }
            return count
        }
    }

    private let engine = Engine()
    private let stereo = PlatformPCMFormat(sampleRate: 48_000, channels: 2)

    private func audio() -> LinuxAudio { LinuxAudio(native: engine.native()) }

    private func output(_ source: PlatformPCMSource = Counter(), audio: LinuxAudio? = nil) throws -> PlatformPCMOutput {
        try XCTUnwrap((audio ?? self.audio()).makeOutput(stereo, speed: 1.5, gain: 0.5, source: source))
    }

    func testOnlyFormatsTheDriverCanPlayGetAnOutputAndNothingIsOpenedBeforeStart() throws {
        let linux = audio()
        for (rate, channels) in [(0, 2), (3999, 1), (192_001, 2), (48_000, 0), (48_000, 3)] {
            XCTAssertNil(linux.makeOutput(PlatformPCMFormat(sampleRate: rate, channels: channels), speed: 1, gain: 1, source: Counter()))
        }
        XCTAssertNotNil(linux.makeOutput(PlatformPCMFormat(sampleRate: 4000, channels: 1), speed: 1, gain: 1, source: Counter()))
        let output = try output(audio: linux)
        XCTAssertFalse(output.isRunning)
        XCTAssertEqual(engine.calls, [])
    }

    func testWithoutASoundServerThereIsNoOutputAndOneThatComesLaterIsUsed() throws {
        let linux = audio()
        engine.served = false
        XCTAssertNil(linux.makeOutput(stereo, speed: 1, gain: 1, source: Counter()))
        XCTAssertEqual(engine.calls, [])
        engine.served = true
        let output = try output(audio: linux)
        XCTAssertTrue(output.start())
        output.close()
    }

    func testInstallGivesThePlatformTheSoundAndKeepsItsOtherServices() {
        let before = Platform.current
        defer {
            Platform.installAudio(nil)
            Platform.install(before)
        }
        let platform = Platform.headless()
        Platform.install(platform)
        let pasteboard = platform.pasteboard
        XCTAssertTrue(LinuxAudio.install(engine.native()))
        XCTAssertTrue(Platform.current === platform)
        XCTAssertTrue(Platform.current.pasteboard === pasteboard)
        XCTAssertNotNil(Platform.current.audio.makeOutput(stereo, speed: 1, gain: 1, source: Counter()))
    }

    func testStartAnswersWhatTheDriverAnsweredAndAFailedStartLeavesNothingBehind() throws {
        for answer: Int32 in [1, 2] {
            engine.answer = answer
            let output = try output()
            XCTAssertFalse(output.start())
            XCTAssertFalse(output.isRunning)
            output.close()
        }
        XCTAssertEqual(engine.calls, ["open 48000 2", "open 48000 2"])
        XCTAssertEqual(engine.closed, [])
        engine.answer = 0
        let output = try output()
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)
        output.close()
        XCTAssertEqual(engine.closed.count, 1)
    }

    func testStartNeverWaitsForTheMainThread() throws {
        let output = try output()
        let done = DispatchSemaphore(value: 0)
        var started = false
        DispatchQueue.global().async {
            started = output.start()
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(started)
        output.close()
    }

    func testTheSpeedAndTheGainOfTheMakerReachTheDriverOnceItIsOpenAndLaterChangesFollow() throws {
        let output = try output()
        output.setSpeed(2)
        output.setVolume(0.25)
        XCTAssertEqual(engine.lock.withLock { engine.speeds.count + engine.gains.count }, 0)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        output.setSpeed(0.75)
        output.setVolume(0)
        XCTAssertEqual(engine.lock.withLock { engine.speeds[id] }, [2, 0.75])
        XCTAssertEqual(engine.lock.withLock { engine.gains[id] }, [0.25, 0])
        output.close()
    }

    func testTheDriverIsFedExactlyWhatItAsksForInOrderAndNeverBeforeItAsks() throws {
        let source = Counter()
        let output = try output(source)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        XCTAssertEqual(source.counts, [])
        engine.ask(id, 96)
        engine.ask(id, 40)
        engine.ask(id, 8)
        XCTAssertEqual(source.counts, [96, 40, 8])
        XCTAssertEqual(engine.lock.withLock { engine.heard[id] }, (0 ..< 144).map { UInt8($0) })
        output.close()
    }

    func testAPausedOutputPullsNothingAndResumesWithoutReopening() throws {
        let source = Counter()
        let output = try output(source)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        output.stop()
        XCTAssertFalse(output.isRunning)
        engine.ask(id, 64)
        XCTAssertEqual(source.counts, [])
        XCTAssertTrue(output.start())
        XCTAssertEqual(source.counts, [64])
        XCTAssertEqual(engine.calls, ["open 48000 2", "run true", "run false", "run true"])
        output.close()
    }

    func testASeekFlushesTheDriverThenRepositionsExactlyOnceWithNoPullInBetween() throws {
        let source = Counter()
        let output = try output(source)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        engine.ask(id, 16)
        var repositions = 0
        var rendersDuringReset = 0
        let inside = DispatchSemaphore(value: 0)
        let leave = DispatchSemaphore(value: 0)
        source.inside = {
            inside.signal()
            leave.wait()
        }
        let pull = Thread { self.engine.ask(id, 32) }
        pull.start()
        XCTAssertEqual(inside.wait(timeout: .now() + 5), .success)
        let seeking = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            output.reset {
                repositions += 1
                rendersDuringReset = source.counts.count
            }
            seeking.signal()
        }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(repositions, 0)
        source.inside = nil
        leave.signal()
        XCTAssertEqual(seeking.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(repositions, 1)
        XCTAssertEqual(rendersDuringReset, 2)
        XCTAssertEqual(engine.calls.last, "flush")
        XCTAssertEqual(engine.lock.withLock { engine.heard[id] }, [])
        output.close()
    }

    func testAResetOfAnOutputThatNeverStartedStillRepositionsOnce() throws {
        var repositions = 0
        try output().reset { repositions += 1 }
        XCTAssertEqual(repositions, 1)
        XCTAssertEqual(engine.calls, [])
    }

    func testNothingIsPulledAfterCloseReturnsEvenWhenAPullWasInFlight() throws {
        let source = Counter()
        let output = try output(source)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        let inside = DispatchSemaphore(value: 0)
        let leave = DispatchSemaphore(value: 0)
        source.inside = {
            inside.signal()
            leave.wait()
        }
        let pull = Thread { self.engine.ask(id, 16) }
        pull.start()
        XCTAssertEqual(inside.wait(timeout: .now() + 5), .success)
        let closing = DispatchSemaphore(value: 0)
        var rendersAtClose = 0
        DispatchQueue.global().async {
            output.close()
            rendersAtClose = source.counts.count
            closing.signal()
        }
        Thread.sleep(forTimeInterval: 0.05)
        source.inside = nil
        leave.signal()
        XCTAssertEqual(closing.wait(timeout: .now() + 5), .success)
        engine.lock.withLock { engine.asked[id] = 64 }
        engine.wants[id]?(id)
        XCTAssertEqual(source.counts.count, rendersAtClose)
        XCTAssertFalse(output.start())
    }

    func testAnOutputDroppedRightAfterItsStartClosesTheDriverAndLateCallsAreIgnored() throws {
        let source = Counter()
        var output: PlatformPCMOutput? = try self.output(source)
        XCTAssertTrue(output?.start() ?? false)
        let id = try XCTUnwrap(engine.ids().first)
        output = nil
        XCTAssertEqual(engine.closed, [id])
        engine.ask(id, 32)
        XCTAssertEqual(source.counts, [])
    }

    func testSeveralOutputsPlayAtOnceWithTheirOwnBytes() throws {
        let linux = audio()
        let sources = (0 ..< 3).map { _ in Counter() }
        for (index, source) in sources.enumerated() { source.next = UInt8(index * 80) }
        let outputs = try sources.map { try output($0, audio: linux) }
        XCTAssertTrue(outputs.allSatisfy { $0.start() })
        let ids = engine.ids()
        XCTAssertEqual(ids.count, 3)
        for (offset, id) in ids.enumerated() { engine.ask(id, 8 + offset) }
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(engine.lock.withLock { engine.heard[id] }, (0 ..< 8 + index).map { UInt8(index * 80 + $0) })
        }
        outputs[1].close()
        engine.ask(ids[0], 4)
        XCTAssertEqual(sources[1].counts, [9])
        XCTAssertEqual(sources[0].counts, [8, 4])
        outputs.forEach { $0.close() }
    }

    func testALostDeviceStopsTheOutputOnceTellsTheObserversAndRefusesAnotherStart() throws {
        let linux = audio()
        var told = 0
        let watching = try XCTUnwrap(linux.observeDefaultOutput { told += 1 })
        let output = try output(audio: linux)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first(where: { engine.wants[$0] != nil }))
        engine.lock.withLock { engine.states[id] = 1 }
        engine.ask(id, 16)
        engine.ask(id, 16)
        XCTAssertEqual(told, 1)
        XCTAssertFalse(output.isRunning)
        XCTAssertFalse(output.start())
        output.close()
        watching.cancel()
    }

    func testAServerThatStopsAnsweringIsPulledNoFurtherAndGivingItUpIsToldOnce() throws {
        let linux = audio()
        var told = 0
        let watching = try XCTUnwrap(linux.observeDefaultOutput { told += 1 })
        let source = Counter()
        let output = try output(source, audio: linux)
        XCTAssertTrue(output.start())
        let id = try XCTUnwrap(engine.ids().first)
        engine.ask(id, 96)
        output.stop()
        XCTAssertFalse(output.isRunning)
        XCTAssertTrue(output.start())
        XCTAssertEqual(source.counts, [96])
        engine.lock.withLock { engine.states[id] = 1 }
        engine.ask(id, 0)
        XCTAssertEqual(told, 1)
        XCTAssertFalse(output.start())
        output.close()
        watching.cancel()
    }

    func testTheDefaultDeviceObserverFollowsTheDriverAndCancelsCleanly() throws {
        let linux = audio()
        var told = 0
        let watching = try XCTUnwrap(linux.observeDefaultOutput { told += 1 })
        let id = try XCTUnwrap(engine.waitForWatch())
        engine.changed[id]?(id)
        engine.changed[id]?(id)
        XCTAssertEqual(told, 2)
        watching.cancel()
        XCTAssertEqual(engine.unwatched, [id])
        engine.changed[id]?(id)
        XCTAssertEqual(told, 2)
    }

    func testObservingNeverWaitsForTheDriverAndACancelDuringTheWaitUndoesTheWatch() throws {
        let linux = audio()
        let gate = DispatchSemaphore(value: 0)
        engine.watchGate = gate
        var told = 0
        let begun = Date()
        let watching = try XCTUnwrap(linux.observeDefaultOutput { told += 1 })
        XCTAssertLessThan(Date().timeIntervalSince(begun), 2)
        watching.cancel()
        gate.signal()
        let id = try XCTUnwrap(engine.waitForWatch())
        for _ in 0 ..< 500 where engine.lock.withLock({ engine.unwatched.isEmpty }) { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(engine.unwatched, [id])
        engine.changed[id]?(id)
        XCTAssertEqual(told, 0)
    }

    func testAWatchTheDriverRefusesLeavesNoListenerAndNothingToUndo() throws {
        let linux = audio()
        engine.watchAnswer = 2
        var told = 0
        let watching = try XCTUnwrap(linux.observeDefaultOutput { told += 1 })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(engine.lock.withLock { engine.changed.isEmpty })
        XCTAssertEqual(told, 0)
        watching.cancel()
        XCTAssertEqual(engine.unwatched, [])
    }

    func testAWatchThatFailedIsMadeAnewWithTheNextOutputForEveryObserver() throws {
        let linux = audio()
        engine.watchAnswer = 2
        var told = [0, 0]
        let watching = try [0, 1].map { index in try XCTUnwrap(linux.observeDefaultOutput { told[index] += 1 }) }
        Thread.sleep(forTimeInterval: 0.3)
        engine.lock.withLock { engine.watchAnswer = 0 }
        let first = try output(audio: linux)
        XCTAssertTrue(first.start())
        let lost = try XCTUnwrap(engine.ids().first)
        for _ in 0 ..< 500 where engine.lock.withLock({ engine.changed.count < 2 }) { Thread.sleep(forTimeInterval: 0.01) }
        let watches = engine.lock.withLock { engine.changed }
        XCTAssertEqual(watches.count, 2)
        XCTAssertEqual(told, [0, 0])
        watches.forEach { $1($0) }
        XCTAssertEqual(told, [1, 1])
        engine.lock.withLock { engine.states[lost] = 1 }
        engine.ask(lost, 16)
        XCTAssertEqual(told, [2, 2])
        let (tried, dying) = (engine.lock.withLock { engine.watched }, try output(audio: linux))
        engine.lock.withLock { engine.diesAtOnce = true }
        XCTAssertFalse(dying.start())
        engine.lock.withLock { engine.diesAtOnce = false }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(engine.lock.withLock { engine.watched }, tried)
        let second = try output(audio: linux)
        XCTAssertTrue(second.start())
        for _ in 0 ..< 500 where engine.lock.withLock({ engine.unwatched.count < 2 }) { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(Set(engine.unwatched), Set(watches.keys))
        watches.forEach { $1($0) }
        XCTAssertEqual(told, [3, 3])
        watching.forEach { $0.cancel() }
        XCTAssertEqual(Set(engine.unwatched), Set(engine.changed.keys))
        engine.changed.forEach { $1($0) }
        XCTAssertEqual(told, [3, 3])
    }

    func testTheListOfDevicesIsReadWithTheDefaultMarked() {
        engine.list = "-\talsa_output.a\tBuilt-in Audio\n*\tbluez_sink.b\tHeadset\t1\n-\tbroken\n"
        XCTAssertEqual(audio().devices(), [
            LinuxOutputDevice(name: "alsa_output.a", description: "Built-in Audio", isDefault: false),
            LinuxOutputDevice(name: "bluez_sink.b", description: "Headset\t1", isDefault: true),
        ])
        engine.list = ""
        XCTAssertEqual(audio().devices(), [])
    }

    func testTheClocksFollowTheHostAndStandStillUntilSet() {
        let clock = audio().makeOutputClock()
        XCTAssertEqual(clock.rate, 0)
        XCTAssertTrue(clock.setRate(1, anchoredAt: 10))
        XCTAssertEqual(clock.rate, 1)
        XCTAssertGreaterThanOrEqual(clock.seconds, 10)
        XCTAssertEqual(audio().makeHostClock().rate, 0)
    }

    func testStartStopSeekAndCloseFromManyThreadsNeverHangOrPullAfterClose() throws {
        let linux = audio()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "outputs", attributes: .concurrent)
        for round in 0 ..< 200 {
            group.enter()
            queue.async {
                defer { group.leave() }
                let source = Counter()
                guard let output = linux.makeOutput(self.stereo, speed: 1, gain: 1, source: source) else { return XCTFail() }
                XCTAssertTrue(output.start())
                let id = Thread.current.threadDictionary["output"] as? UInt32 ?? 0
                let feeder = Thread { for _ in 0 ..< 200 { self.engine.ask(id, 16) } }
                feeder.start()
                for step in 0 ..< 40 {
                    switch (round + step) % 4 {
                    case 0: output.stop()
                    case 1: _ = output.start()
                    case 2: output.reset {}
                    default: output.setVolume(Float(step) / 40)
                    }
                }
                output.close()
                let pulled = source.count
                let wants = self.engine.lock.withLock { () -> LinuxNativeSound.Wants? in
                    self.engine.asked[id] = 64
                    return self.engine.wants[id]
                }
                wants?(id)
                XCTAssertEqual(source.count, pulled)
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success)
    }
}
