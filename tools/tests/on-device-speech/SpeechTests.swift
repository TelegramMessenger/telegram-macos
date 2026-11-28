import XCTest

final class SpeechModelPolicyTests: XCTestCase {
    func testMissingModelFollowsAutoDownloadOrExplicitRequest() {
        XCTAssertTrue(SpeechModelPolicy.allowsDownload(connected: true, wifi: false, autoDownload: true, replacingInstalled: false, explicit: false))
        XCTAssertTrue(SpeechModelPolicy.allowsDownload(connected: true, wifi: false, autoDownload: false, replacingInstalled: false, explicit: true))
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: true, wifi: true, autoDownload: false, replacingInstalled: false, explicit: false))
    }

    func testChangedDocumentReplacesInstalledModelOnlyOnUnmeteredNetworkWithAutoDownload() {
        XCTAssertTrue(SpeechModelPolicy.allowsDownload(connected: true, wifi: true, autoDownload: true, replacingInstalled: true, explicit: false))
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: true, wifi: false, autoDownload: true, replacingInstalled: true, explicit: false))
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: true, wifi: true, autoDownload: false, replacingInstalled: true, explicit: false))
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: true, wifi: false, autoDownload: true, replacingInstalled: true, explicit: true))
    }

    func testNothingDownloadsOffline() {
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: false, wifi: true, autoDownload: true, replacingInstalled: false, explicit: true))
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: false, wifi: true, autoDownload: true, replacingInstalled: true, explicit: false))
    }

    func testCatalogRefreshIsRateLimitedToOncePerMinute() {
        XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: 59, elapsedInProcess: nil, cachedAge: 1_000_000, available: true, appUpdated: true, requested: true))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: 60, elapsedInProcess: nil, cachedAge: 0, available: true, appUpdated: false, requested: true))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: 0, available: true, appUpdated: false, requested: true))
    }

    func testCatalogRefreshIsDailyWhenAvailableAndHourlyWhenEmpty() {
        XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: 3_600, cachedAge: 0, available: true, appUpdated: false, requested: false))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: 86_400, cachedAge: 0, available: true, appUpdated: false, requested: false))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: 3_600, cachedAge: 0, available: false, appUpdated: false, requested: false))
        XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: 3_599, cachedAge: 0, available: false, appUpdated: false, requested: false))
    }

    func testFirstRefreshInProcessUsesCacheAgeAndAppUpdates() {
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: 0, available: true, appUpdated: true, requested: false))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: 86_400, available: true, appUpdated: false, requested: false))
        XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: 86_399, available: true, appUpdated: false, requested: false))
    }
}

final class SpeechLanguageVerdictTests: XCTestCase {
    private func verdict(_ probabilities: [String: Float], seconds: Double) -> SpeechLanguageVerdict {
        return SpeechLanguageVerdict(probabilities: probabilities, speechSeconds: seconds)
    }

    func testThresholdsGrowLooserWithMoreSpeech() {
        XCTAssertNil(verdict(["en": 0.99], seconds: 0.9).language())
        XCTAssertNil(verdict(["en": 0.84, "de": 0.16], seconds: 1.5).language())
        XCTAssertEqual(verdict(["en": 0.85, "de": 0.15], seconds: 1.5).language(), "en")
        XCTAssertEqual(verdict(["en": 0.75, "de": 0.25], seconds: 3).language(), "en")
        XCTAssertEqual(verdict(["en": 0.60, "de": 0.40], seconds: 6).language(), "en")
        XCTAssertEqual(verdict(["en": 0.50, "de": 0.50], seconds: 20).language(), "de")
    }

    func testSwitchingAwayFromThePreviousLanguageNeedsEightyPercent() {
        XCTAssertNil(verdict(["de": 0.79, "en": 0.21], seconds: 20).language(previous: "en"))
        XCTAssertEqual(verdict(["de": 0.80, "en": 0.20], seconds: 20).language(previous: "en"), "de")
        XCTAssertEqual(verdict(["en": 0.55, "de": 0.45], seconds: 20).language(previous: "en"), "en")
    }

    func testNoVerdictForOtherOrSilence() {
        XCTAssertNil(verdict(["other": 0.9, "en": 0.1], seconds: 20).language())
        XCTAssertNil(verdict(["nospeech": 0.9], seconds: 20).language())
    }

    func testSpeechOnlyDropsSilenceAndKeepsSpeech() {
        let silence = [Float](repeating: 0, count: 16_000)
        let tone = (0 ..< 16_000).map { Float(sin(Double($0) * 0.1)) * 0.5 }
        let kept = SpeechLanguageVerdict.speechOnly(silence + tone + silence)
        XCTAssertGreaterThanOrEqual(kept.count, tone.count)
        XCTAssertLessThan(kept.count, tone.count + 2 * 8 * 480)
        XCTAssertEqual(SpeechLanguageVerdict.speechOnly([]), [])
    }
}

final class SpeechRoutingTests: XCTestCase {
    private let routing = SpeechRouting(groups: ["en,ru,uk": ["en", "ru", "uk"], "de,fr": ["de", "fr"]], installed: ["en,ru,uk"])

    func testStartsOnTheModelOfTheFirstCoveredCandidate() {
        let route = routing.starting(candidates: ["it", "de-DE", "en_US"], fallback: false)
        XCTAssertEqual(route?.key, "de,fr")
        XCTAssertEqual(route?.languages, ["de"])
    }

    func testUncoveredLanguagesFallBackToTheInstalledModelOnlyWhenAllowed() {
        XCTAssertNil(routing.starting(candidates: ["it"], fallback: false))
        let fallback = routing.starting(candidates: ["it"], fallback: true)
        XCTAssertEqual(fallback?.key, "en,ru,uk")
        XCTAssertEqual(fallback?.languages, ["en"])
    }

    func testLanguageInTheCurrentModelKeepsIt() {
        let current = routing.starting(candidates: ["en"], fallback: false)!
        let next = routing.route(for: "uk", current: current, sure: false)
        XCTAssertEqual(next?.key, "en,ru,uk")
        XCTAssertEqual(next?.languages, ["uk"])
    }

    func testUnsureSwitchToAMissingModelWaitsForCertainty() {
        let current = routing.starting(candidates: ["en"], fallback: false)!
        XCTAssertNil(routing.route(for: "fr", current: current, sure: false))
        XCTAssertEqual(routing.route(for: "fr", current: current, sure: true)?.key, "de,fr")
        XCTAssertNil(routing.route(for: "other", current: current, sure: true))
    }

    func testLanguageCodes() {
        XCTAssertEqual(speechLanguageCode("en-US"), "en")
        XCTAssertEqual(speechLanguageCode("zh_Hans"), "zh")
        XCTAssertEqual(speechLanguageCode("fil"), "fil")
        XCTAssertNil(speechLanguageCode("english"))
        XCTAssertNil(speechLanguageCode(""))
    }
}
