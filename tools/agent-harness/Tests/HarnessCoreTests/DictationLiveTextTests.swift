import XCTest
@testable import HarnessCore

final class DictationLiveTextTests: XCTestCase {
    let ms = DictationClock.millisecond
    let t0: UInt64 = 10 * DictationClock.second
    let loud = DictationClipStats(samples: 16_000, loudestDBFS: -20)
    let plan = DictationEnginePlan(choice: .automatic, primary: .dictationTranscriber, locale: "en-GB", fallback: .whisper, locales: ["en-GB", "ru-RU"])

    func recording() -> (DictationSessionMachine, UInt64) {
        var machine = DictationSessionMachine(options: DictationSessionOptions(warm: true, sounds: false), plan: plan)
        _ = machine.handle(.gesture(.start, at: t0))
        let id = machine.capture!.id
        _ = machine.handle(.timer(.intentional, session: id, at: t0 + 300 * ms))
        return (machine, id)
    }

    func testTranscriptUpdatesFlowWhileRecordingAndTranscribing() {
        var (machine, id) = recording()
        let update = DictationTranscriptUpdate(committed: "Hello", volatile: "there", language: "en")
        XCTAssertEqual(machine.handle(.transcript(session: id, update: update)), [.transcript(session: id, update: update)])
        XCTAssertEqual(machine.handle(.transcript(session: id + 1, update: update)), [])
        _ = machine.handle(.gesture(.finish, at: t0 + 2 * DictationClock.second))
        XCTAssertEqual(machine.handle(.transcript(session: id, update: update)), [.transcript(session: id, update: update)])
        _ = machine.handle(.captured(session: id, clip: loud))
        XCTAssertEqual(machine.jobs.first?.phase, .transcribing)
        XCTAssertEqual(machine.handle(.transcript(session: id, update: update)), [.transcript(session: id, update: update)])
        _ = machine.handle(.recognized(job: id, engine: .dictationTranscriber, result: .success("Hello there")))
        XCTAssertEqual(machine.handle(.transcript(session: id, update: update)), [])
    }

    func testTranscriptUpdatesStopAfterCancelAndAfterAWhisperRetry() {
        var (machine, id) = recording()
        _ = machine.handle(.gesture(.cancel, at: t0 + DictationClock.second))
        XCTAssertEqual(machine.handle(.transcript(session: id, update: DictationTranscriptUpdate(committed: "late"))), [])
        var (retrying, job) = recording()
        _ = retrying.handle(.gesture(.finish, at: t0 + 2 * DictationClock.second))
        _ = retrying.handle(.captured(session: job, clip: loud))
        XCTAssertEqual(retrying.handle(.recognized(job: job, engine: .dictationTranscriber, result: .failure(.failed("boom")))), [.rerun(job: job, engine: .whisper)])
        XCTAssertEqual(retrying.handle(.transcript(session: job, update: DictationTranscriptUpdate(committed: "late"))), [])
    }

    func testTheDriverForwardsRecognizerUpdatesToTheTranscriptDependency() throws {
        let updates = DictationLanguageTests.UpdateLog()
        let seen = expectation(description: "transcript")
        seen.assertForOverFulfill = false
        final class Talker: DictationRecognizer, @unchecked Sendable {
            let kind = DictationEngineKind.dictationTranscriber
            let relay = DictationUpdateRelay()
            var onUpdate: DictationUpdateHandler? {
                get { relay.value }
                set { relay.value = newValue }
            }
            func prepare(locale: Locale) async throws {}
            func begin() {}
            func append(_ samples: [Float]) {
                relay.send(DictationTranscriptUpdate(committed: "Привет", volatile: "как", language: "ru"))
            }
            func finish() async throws -> String { "Привет как" }
            func cancel() async {}
        }
        var dependencies = DictationSessionDependencies(
            now: { self.t0 },
            schedule: { _, _ in },
            locale: { Locale(identifier: "ru-RU") },
            makeRecognizer: { _ in Talker() },
            insert: { _, _, _ in }
        )
        dependencies.transcript = { id, update in
            XCTAssertEqual(id, 1)
            updates.append(update)
            seen.fulfill()
        }
        let driver = DictationSessionDriver(machine: DictationSessionMachine(options: DictationSessionOptions(warm: true, sounds: false), plan: plan), dependencies: dependencies)
        driver.queue.sync {
            driver.handle(.gesture(.start, at: t0))
            driver.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        }
        driver.ingest([Float](repeating: 0.1, count: 1_600), at: t0 + 320 * ms)
        wait(for: [seen], timeout: 5)
        XCTAssertEqual(updates.all.first?.committed, "Привет")
        XCTAssertEqual(updates.all.first?.language, "ru")
    }

    func testLiveWordsKeepIdentitiesAndMarkOnlyNewWordsFresh() {
        var words = DictationLiveWords()
        let first = words.update(committed: "", volatile: "Hello")
        XCTAssertEqual(first.count, 1)
        let id = words.words[0].id
        XCTAssertFalse(words.words[0].committed)
        let second = words.update(committed: "Hello", volatile: "there friend")
        XCTAssertEqual(words.words.map(\.text), ["Hello", "there", "friend"])
        XCTAssertEqual(words.words[0].id, id)
        XCTAssertTrue(words.words[0].committed)
        XCTAssertEqual(second.count, 2)
        let third = words.update(committed: "Hello", volatile: "their friend")
        XCTAssertEqual(third.count, 1)
        XCTAssertTrue(third.contains(words.words[1].id))
        XCTAssertFalse(words.clipped)
        words.update(committed: String(repeating: "word ", count: 30), volatile: "")
        XCTAssertTrue(words.clipped)
        XCTAssertLessThanOrEqual(words.visible.map(\.text).joined(separator: " ").count, DictationLiveWords.visibleCharacters)
        words.reset()
        XCTAssertTrue(words.words.isEmpty)
    }

    func testTheAccumulatorJoinsFinalsAndReplacesTheVolatileTail() {
        var transcript = DictationTranscriptAccumulator()
        transcript.add("Hello", final: false, confidence: 0.4)
        XCTAssertEqual(transcript.update, DictationTranscriptUpdate(committed: "", volatile: "Hello", confidence: 0.4))
        transcript.add("Hello there.", final: true, confidence: 0.9)
        transcript.add("How", final: false, confidence: nil)
        XCTAssertEqual(transcript.update.committed, "Hello there.")
        XCTAssertEqual(transcript.update.volatile, "How")
        XCTAssertEqual(transcript.update.text, "Hello there. How")
        transcript.add("How are you?", final: true, confidence: 0.8)
        XCTAssertEqual(transcript.finalized, "Hello there. How are you?")
    }

    func testLiveTypingTypesOnlyNewCommittedTextWithSpacing() {
        var typing = DictationLiveTyping()
        XCTAssertNil(typing.chunk(committed: ""))
        XCTAssertEqual(typing.chunk(committed: "Hello there."), "Hello there.")
        XCTAssertNil(typing.chunk(committed: "Hello there."))
        XCTAssertEqual(typing.chunk(committed: "Hello there. How are"), " How are")
        XCTAssertEqual(typing.chunk(committed: "Hello there. How are you?"), " you?")
        XCTAssertEqual(typing.typed, "Hello there. How are you?")
        XCTAssertEqual(typing.remainder(final: "Hello there. How are you? Fine"), " Fine")
        XCTAssertEqual(typing.remainder(final: "Hello there. How are you? Fine"), "")
        XCTAssertEqual(typing.typed, "Hello there. How are you? Fine")
    }

    func testLiveTypingContinuesAfterThePreviousDictationLikeAPaste() {
        var typing = DictationLiveTyping(previous: "I went home.")
        XCTAssertEqual(typing.chunk(committed: "then I slept"), " Then I slept")
        var lower = DictationLiveTyping(previous: "I went home")
        XCTAssertEqual(lower.chunk(committed: "And then I slept"), " and then I slept")
        var untouched = DictationLiveTyping()
        XCTAssertEqual(untouched.remainder(final: " Hi "), "Hi")
    }

    func testLiveTypingNeverDeletesAndStopsWhenCommittedTextIsRewritten() {
        var typing = DictationLiveTyping()
        XCTAssertEqual(typing.chunk(committed: "Hello world"), "Hello world")
        XCTAssertNil(typing.chunk(committed: "Yellow world and more"))
        XCTAssertTrue(typing.halted)
        XCTAssertNil(typing.chunk(committed: "Hello world and more"))
        XCTAssertEqual(typing.typed, "Hello world")
        XCTAssertEqual(typing.remainder(final: "Hello, world and more"), " and more")
        var focus = DictationLiveTyping()
        XCTAssertTrue(focus.adds("Hi"))
        XCTAssertEqual(focus.chunk(committed: "Hi"), "Hi")
        XCTAssertFalse(focus.adds(" Hi "))
        XCTAssertTrue(focus.adds("Hi there"))
        focus.halt()
        XCTAssertFalse(focus.adds("Hi there"))
        XCTAssertNil(focus.chunk(committed: "Hi there"))
    }

    func testLiveTypingNeedsTheSameAppAndFieldAndANormalPasteRoute() {
        let app = DictationPasteApp(pid: 10)
        let other = DictationPasteApp(pid: 11)
        XCTAssertTrue(DictationLiveTyping.allows(route: .paste, press: app, front: app, sameElement: true))
        XCTAssertFalse(DictationLiveTyping.allows(route: .paste, press: app, front: app, sameElement: false))
        XCTAssertFalse(DictationLiveTyping.allows(route: .paste, press: app, front: other, sameElement: true))
        XCTAssertFalse(DictationLiveTyping.allows(route: .paste, press: nil, front: app, sameElement: true))
        XCTAssertFalse(DictationLiveTyping.allows(route: .secureField, press: app, front: app, sameElement: true))
        XCTAssertFalse(DictationLiveTyping.allows(route: .copy(DictationPasteRules.copiedMessage), press: app, front: app, sameElement: true))
        let secure = DictationPasteRules.route(mode: .continue, press: app, front: app, secureAtPress: false, secureNow: false, trusted: true, agentDesktopKey: false, secureInput: true)
        XCTAssertFalse(DictationLiveTyping.allows(route: secure, press: app, front: app, sameElement: true))
    }

    func testLiveTypingWaitsForTheLanguageDecisionAndTheSetting() {
        var settings = DictationSettings()
        let decided = DictationTranscriptUpdate(committed: "Привет", volatile: "", language: "ru", decided: true)
        XCTAssertTrue(DictationLiveTyping.enabled(settings: settings, update: decided))
        XCTAssertFalse(DictationLiveTyping.enabled(settings: settings, update: DictationTranscriptUpdate(committed: "", volatile: "Привет", decided: false)))
        XCTAssertFalse(DictationLiveTyping.enabled(settings: settings, update: DictationTranscriptUpdate(committed: "", volatile: "Привет", decided: true)))
        settings.typeAsYouSpeak = false
        XCTAssertFalse(DictationLiveTyping.enabled(settings: settings, update: decided))
        settings.typeAsYouSpeak = true
        settings.copyOnly = true
        XCTAssertFalse(DictationLiveTyping.enabled(settings: settings, update: decided))
        XCTAssertFalse(DictationLiveTyping.pastes(String(repeating: "a", count: DictationLiveTyping.pasteThreshold)))
        XCTAssertTrue(DictationLiveTyping.pastes(String(repeating: "a", count: DictationLiveTyping.pasteThreshold + 1)))
    }

    func testLiveTypedChunksBecomeMarkedKeyEventsWithNoModifiers() throws {
        let events = try XCTUnwrap(DictationKeystrokes.typingEvents(" как дела"))
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertEqual(event.flags.rawValue & DictationKeystrokes.pasteModifiers, 0)
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), DictationEventTap.marker)
        }
    }
}

final class DictationStableWordsTests: XCTestCase {
    func testWordsBecomeTypeableAfterTwoUnchangedUpdatesAndNeverTheLastWord() {
        var words = DictationStableWords()
        XCTAssertEqual(words.typeable(committed: "", volatile: "hello"), "")
        XCTAssertEqual(words.typeable(committed: "", volatile: "hello wor"), "")
        XCTAssertEqual(words.typeable(committed: "", volatile: "hello world"), "hello")
        XCTAssertEqual(words.typeable(committed: "", volatile: "hello world how"), "hello")
        XCTAssertEqual(words.typeable(committed: "", volatile: "hello world how are"), "hello world")
    }

    func testAChangedWordResetsEverythingAfterIt() {
        var words = DictationStableWords()
        _ = words.typeable(committed: "", volatile: "one two three")
        _ = words.typeable(committed: "", volatile: "one two three")
        XCTAssertEqual(words.typeable(committed: "", volatile: "one too three four"), "one")
    }

    func testCommittedTextLeadsTheStableWords() {
        var words = DictationStableWords()
        _ = words.typeable(committed: "Hi there.", volatile: "how are")
        _ = words.typeable(committed: "Hi there.", volatile: "how are")
        XCTAssertEqual(words.typeable(committed: "Hi there.", volatile: "how are you"), "Hi there. how are")
    }
}

final class DictationLiveTypingTruncatedFinalTests: XCTestCase {
    func testAFinalThatLostWordsNeverErasesWhatWasTyped() {
        var typing = DictationLiveTyping()
        _ = typing.chunk(committed: "please send the report")
        _ = typing.chunk(committed: "please send the report to the team")
        XCTAssertEqual(typing.remainder(final: "The meeting starts tomorrow"), "")
    }
}
