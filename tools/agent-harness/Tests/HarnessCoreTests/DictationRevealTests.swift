import XCTest
@testable import HarnessCore

final class DictationRevealTests: XCTestCase {
    let ms = DictationClock.millisecond
    let t0: UInt64 = 10 * DictationClock.second
    let plan = DictationEnginePlan(choice: .automatic, primary: .dictationTranscriber, locale: "en-GB", fallback: .whisper)

    func testTheAppRevealsOnlyOnceAPressIsADictation() {
        let options = DictationSessionOptions(settings: DictationSettings())
        XCTAssertEqual(options.timing.revealGrace, options.timing.minimumHold)
        var session = DictationSessionMachine(options: options, plan: plan)
        let start = session.handle(.gesture(.start, at: t0))
        XCTAssertTrue(start.contains(.schedule(.reveal, session: 1, at: t0 + 300 * ms)))
        XCTAssertFalse(start.contains(.indicator(.started)))
    }

    func testAChordOrAQuickTapNeverShowsTheIndicatorOrPlaysTheStartTone() {
        for release: UInt64 in [60, 150, 250] {
            var session = DictationSessionMachine(options: DictationSessionOptions(settings: DictationSettings()), plan: plan)
            var effects = session.handle(.gesture(.start, at: t0))
            let id = session.capture!.id
            effects += session.handle(.gesture(.discard(.hidKey), at: t0 + release * ms))
            effects += session.handle(.timer(.reveal, session: id, at: t0 + 300 * ms))
            effects += session.handle(.timer(.intentional, session: id, at: t0 + 300 * ms))
            XCTAssertFalse(effects.contains(.indicator(.started)), "released at \(release) ms")
            XCTAssertFalse(effects.contains(.tone(.start)), "released at \(release) ms")
        }
    }

    func testAHoldRevealsAtTheHoldThresholdOpensTheMicAndTonesOnceItHears() {
        var session = DictationSessionMachine(options: DictationSessionOptions(settings: DictationSettings()), plan: plan)
        _ = session.handle(.gesture(.start, at: t0))
        let id = session.capture!.id
        var effects = session.handle(.timer(.reveal, session: id, at: t0 + 300 * ms))
        effects += session.handle(.timer(.intentional, session: id, at: t0 + 300 * ms))
        XCTAssertTrue(effects.contains(.indicator(.started)))
        XCTAssertTrue(effects.contains(.openMicrophone(session: id)))
        XCTAssertFalse(effects.contains(.tone(.start)), "no tone before the mic can hear")
        XCTAssertEqual(session.capture?.phase, .recording)
        XCTAssertEqual(session.handle(.audioOpened(session: id, at: t0 + 420 * ms)), [.tone(.start)])
    }
}
