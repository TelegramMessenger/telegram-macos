import XCTest
@testable import HarnessCore

final class DictationSessionDriverTests: XCTestCase {
    final class FakeRecognizer: DictationRecognizer, @unchecked Sendable {
        let kind: DictationEngineKind
        let reply: Result<String, DictationRecognitionError>
        let lock = NSLock()
        var received: [Float] = []
        var began = false

        init(kind: DictationEngineKind, reply: Result<String, DictationRecognitionError>) {
            self.kind = kind
            self.reply = reply
        }

        func prepare(locale: Locale) async throws {
        }

        func begin() {
            lock.withLock { began = true }
        }

        func append(_ samples: [Float]) {
            lock.withLock { received += samples }
        }

        func finish() async throws -> String {
            try reply.get()
        }

        func cancel() async {
        }
    }

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var timers: [(UInt64, () -> Void)] = []
        var indicator: [DictationIndicatorEvent] = []
        var tones: [DictationTone] = []
        var recognizers: [FakeRecognizer] = []
    }

    func testTheDriverRunsAPressThroughAFallbackToAPaste() throws {
        let ms = DictationClock.millisecond
        let t0: UInt64 = 20 * DictationClock.second
        let box = Box()
        let pasted = expectation(description: "paste")
        var text: String?
        let dependencies = DictationSessionDependencies(
            now: { t0 + 3 * DictationClock.second },
            schedule: { at, work in box.lock.withLock { box.timers.append((at, work)) } },
            locale: { Locale(identifier: "en-US") },
            makeRecognizer: { kind in
                let recognizer = FakeRecognizer(kind: kind, reply: kind == .whisper ? .success("hello from whisper") : .failure(.failed("analyzer")))
                box.lock.withLock { box.recognizers.append(recognizer) }
                return recognizer
            },
            tone: { tone in box.lock.withLock { box.tones.append(tone) } },
            indicator: { event in box.lock.withLock { box.indicator.append(event) } },
            insert: { _, value, done in
                text = value
                done(.pasted, t0 + 4 * DictationClock.second)
                pasted.fulfill()
            }
        )
        let plan = DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, locale: "en-US", fallback: .whisper)
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let tone = (0..<16_000).map { 0.2 * sin(2 * Float.pi * 220 * Float($0) / 16_000) }
        driver.ingest(tone, at: t0 - DictationClock.second)
        driver.gesture(.start, at: t0)
        driver.queue.sync {}
        let timers = box.lock.withLock { box.timers }
        XCTAssertEqual(timers.map(\.0), [t0 + 40 * ms, t0 + 300 * ms])
        timers.forEach { $0.1() }
        driver.queue.sync {}
        driver.ingest(Array(tone.prefix(16_000)), at: t0)
        driver.gesture(.finish, at: t0 + DictationClock.second)
        driver.ingest(Array(tone.prefix(4_800)), at: t0 + DictationClock.second)
        wait(for: [pasted], timeout: 5)
        driver.queue.sync {}
        XCTAssertEqual(text, "hello from whisper")
        let recognizers = box.lock.withLock { box.recognizers }
        XCTAssertEqual(recognizers.map(\.kind), [.speechTranscriber, .whisper])
        XCTAssertEqual(recognizers[1].received.count, (450 + 1_000 + 200) * 16)
        let indicator = box.lock.withLock { box.indicator }
        XCTAssertEqual(indicator.first, .started)
        XCTAssertTrue(indicator.contains(.submitted(job: 1)))
        let completed = expectation(description: "completed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            driver.queue.sync {}
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(box.lock.withLock { box.indicator }.last, .jobCompleted(job: 1))
        XCTAssertEqual(box.lock.withLock { box.tones }, [.start, .stop, .done])
        XCTAssertTrue(driver.queue.sync { driver.machine.isIdle })
    }

    func testABackupPassIsNotMixedWithWhatTheFirstEngineShowed() throws {
        let t0: UInt64 = 20 * DictationClock.second
        let box = Box()
        let pasted = expectation(description: "paste")
        var text: String?
        final class Chatty: DictationRecognizer, @unchecked Sendable {
            let kind = DictationEngineKind.tinyasr
            let relay = DictationUpdateRelay()
            var onUpdate: DictationUpdateHandler? {
                get { relay.value }
                set { relay.value = newValue }
            }
            func prepare(locale: Locale) async throws {}
            func begin() {}
            func append(_ samples: [Float]) {
                relay.send(DictationTranscriptUpdate(committed: "one two three four five six", volatile: "", language: "ru"))
            }
            func finish() async throws -> String { throw DictationRecognitionError.failed("busy") }
            func cancel() async {}
        }
        let dependencies = DictationSessionDependencies(
            now: { t0 + 3 * DictationClock.second },
            schedule: { at, work in box.lock.withLock { box.timers.append((at, work)) } },
            locale: { Locale(identifier: "ru-RU") },
            makeRecognizer: { kind in
                if kind == .tinyasr {
                    return Chatty()
                }
                let recognizer = FakeRecognizer(kind: kind, reply: .success("one two"))
                box.lock.withLock { box.recognizers.append(recognizer) }
                return recognizer
            },
            insert: { _, value, done in
                text = value
                done(.pasted, t0 + 4 * DictationClock.second)
                pasted.fulfill()
            }
        )
        let plan = DictationEnginePlan(choice: .automatic, primary: .tinyasr, locale: "ru-RU", fallback: .speechTranscriber)
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let tone = (0..<16_000).map { 0.2 * sin(2 * Float.pi * 220 * Float($0) / 16_000) }
        driver.ingest(tone, at: t0 - DictationClock.second)
        driver.gesture(.start, at: t0)
        driver.queue.sync {}
        box.lock.withLock { box.timers }.forEach { $0.1() }
        driver.queue.sync {}
        driver.ingest(Array(tone.prefix(16_000)), at: t0)
        driver.queue.sync {}
        driver.gesture(.finish, at: t0 + DictationClock.second)
        driver.ingest(Array(tone.prefix(4_800)), at: t0 + DictationClock.second)
        wait(for: [pasted], timeout: 5)
        driver.queue.sync {}
        XCTAssertEqual(box.lock.withLock { box.recognizers }.map(\.kind), [.speechTranscriber])
        XCTAssertEqual(text, "one two", "the Mac's recognizer heard the whole clip; the words tinyasr showed before it failed are not added to it")
    }

    func testARecordingLeftOnStopsItselfAfterFifteenMinutes() throws {
        let t0: UInt64 = 20 * DictationClock.second
        let box = Box()
        let clock = NSLock()
        var now = t0
        var released = 0
        let dependencies = DictationSessionDependencies(
            now: { clock.withLock { now } },
            schedule: { at, work in box.lock.withLock { box.timers.append((at, work)) } },
            locale: { Locale(identifier: "en-US") },
            makeRecognizer: { kind in
                let recognizer = FakeRecognizer(kind: kind, reply: .success("a long note"))
                box.lock.withLock { box.recognizers.append(recognizer) }
                return recognizer
            },
            tone: { tone in box.lock.withLock { box.tones.append(tone) } },
            indicator: { event in box.lock.withLock { box.indicator.append(event) } },
            insert: { _, _, done in
                done(.pasted, t0)
            },
            releaseGesture: { clock.withLock { released += 1 } }
        )
        let plan = DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, locale: "en-US", fallback: nil)
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let tone = (0..<16_000).map { 0.2 * sin(2 * Float.pi * 220 * Float($0) / 16_000) }
        driver.ingest(tone, at: t0 - DictationClock.second)
        driver.gesture(.start, at: t0)
        driver.queue.sync {}
        box.lock.withLock { box.timers }.forEach { $0.1() }
        driver.queue.sync {}
        driver.ingest(tone, at: t0)
        driver.queue.sync {}
        XCTAssertEqual(driver.queue.sync { driver.machine.capture?.phase }, .recording)
        clock.withLock { now = t0 + DictationSessionDriver.maxRecording + DictationClock.second }
        driver.ingest(tone, at: t0 + DictationSessionDriver.maxRecording)
        driver.queue.sync {}
        XCTAssertNotEqual(driver.queue.sync { driver.machine.capture?.phase }, .recording, "a forgotten recording doesn't keep growing in memory")
        XCTAssertEqual(clock.withLock { released }, 1, "the shortcut is let go too, or a locked shortcut swallows the next press")
    }
}
