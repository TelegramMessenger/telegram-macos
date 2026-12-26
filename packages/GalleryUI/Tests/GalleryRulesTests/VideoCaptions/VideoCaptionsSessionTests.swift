import Foundation
import SwiftSignalKit
import XCTest
@testable import GalleryRules

private struct Route: VideoCaptionsRoute {
    let languages: [String]
    let modelKey: String
}

private final class Speech: VideoCaptionsSpeech {
    let revision = ValuePromise<Int>(0, ignoreRepeated: false)
    var hasLanguageModel = true
    var isInterrupted = false
    var languages: [String?] = ["en"]
    var modelKey = "model"
    var supported: Set<String> = ["en"]
    var isInstalled = true
    var succeeds = true
    private let lock = NSLock()
    private var storedLoads: [Bool] = []
    private var storedParts: [Int] = []
    private var storedIdentified: [Int] = []

    var changes: Signal<Void, NoError> { revision.get() |> map { _ in Void() } }
    var loads: [Bool] { lock.withLock { storedLoads } }
    var parts: [Int] { lock.withLock { storedParts } }
    var identified: [Int] { lock.withLock { storedIdentified } }

    func language(of samples: [Float], explicit: Bool) async -> String? {
        lock.withLock {
            storedIdentified.append(samples.count)
            return languages.count > 1 ? languages.removeFirst() : languages[0]
        }
    }

    func route(language: String) -> Route? {
        supported.contains(language) ? Route(languages: [language], modelKey: modelKey) : nil
    }

    func downloadProgress(for route: Route) -> Signal<Double?, NoError> { .single(nil) }

    func load(_ route: Route, explicit: Bool) async -> String? {
        lock.withLock { storedLoads.append(explicit) }
        return isInstalled ? route.modelKey : nil
    }

    func transcribe(_ samples: [Float], route: Route, with model: String, onWords: ([VideoCaptionsPiece]) -> Bool) -> Bool {
        lock.withLock { storedParts.append(samples.count) }
        return succeeds && onWords([
            VideoCaptionsPiece(word: CaptionWord(text: "Hel", start: 1, end: 1.2), join: false),
            VideoCaptionsPiece(word: CaptionWord(text: "lo", start: 1.2, end: 1.5), join: true),
            VideoCaptionsPiece(word: CaptionWord(text: " ", start: 1.5, end: 1.6), join: false),
            VideoCaptionsPiece(word: CaptionWord(text: "bad", start: .nan, end: 2), join: false),
            VideoCaptionsPiece(word: CaptionWord(text: "there", start: 1.7, end: 2), join: false),
        ])
    }
}

final class VideoCaptionsSessionTests: XCTestCase {
    private var history = VideoCaptionsHistory<Route>()
    private var requests: [Range<Double>] = []
    private var events: [String] = []
    private var cues: [VideoCaptionCue?] = []
    private var time = 1.8
    private var width = 640.0
    private var isPlaying = false
    private var steps = 0

    override func setUp() {
        history = VideoCaptionsHistory()
        requests = []
        events = []
        cues = []
        time = 1.8
    }

    private func session(_ speech: Speech, id: Int = 1, duration: Double = 20, requested: Bool = true, hasAudio: Bool = true) -> VideoCaptionsSession<Speech> {
        let session = VideoCaptionsSession(speech: speech, history: history, id: id, duration: duration, requested: requested, line: { text, _ in
            VideoCaptionLine(width: Double(text.utf16.count) * 10, offset: { Double($0) * 10 })
        }, samples: { [weak self] range in
            self?.requests.append(range)
            return .single(hasAudio ? [Float](repeating: 0, count: Int((range.upperBound - range.lowerBound) * 16000)) : nil)
        })
        session.clock = { [weak self] in
            self?.steps += 1
            return self.map { VideoCaptionsClock(timestamp: $0.time, generationTimestamp: 0, rate: 1, isPlaying: $0.isPlaying, width: $0.width) }
        }
        session.notify = { [weak self] in self?.events.append($0) }
        session.display = { [weak self] in self?.cues.append($0) }
        return session
    }

    private func wait(until condition: @escaping () -> Bool, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), line: line)
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    func testRecognizesJoinsAndShowsWords() {
        let speech = Speech()
        let session = session(speech)
        session.start()
        wait(until: { self.cues.last??.text == "Hello there" })
        XCTAssertEqual(cues.last??.x, 60)
        XCTAssertEqual(requests, [0 ..< 20, 0 ..< 20])
        XCTAssertEqual(speech.loads, [true])
        XCTAssertFalse(events.contains("failed"))
        withExtendedLifetime(session) {}
    }

    func testOnlyAPlayingVideoTakesSteps() {
        let session = session(Speech())
        session.start()
        wait(until: { self.cues.last??.text == "Hello there" })
        func taken(after change: () -> Void) -> Int {
            settle()
            steps = 0
            change()
            session.update()
            settle()
            return steps
        }
        XCTAssertEqual(taken { time = 1.3 }, 1)
        XCTAssertEqual(cues.last??.x, 0)
        XCTAssertEqual(taken { width = 500 }, 1)
        XCTAssertEqual(cues.last??.fontSize, 19)
        XCTAssertGreaterThan(taken { isPlaying = true }, 3)
        XCTAssertEqual(taken { (isPlaying, time) = (false, 1.8) }, 1)
        XCTAssertEqual(cues.last??.x, 60)
    }

    func testReopenedVideoUsesWordsItAlreadyHas() {
        let speech = Speech()
        var first: VideoCaptionsSession<Speech>? = session(speech)
        first?.start()
        wait(until: { self.cues.last??.text == "Hello there" })
        first = nil
        requests = []
        cues = []
        let second = session(speech)
        second.start()
        wait(until: { self.cues.last??.text == "Hello there" })
        XCTAssertEqual(requests, [])
        withExtendedLifetime(second) {}
    }

    func testHistoryKeepsEightVideos() {
        let speech = Speech()
        speech.languages = [nil]
        for id in 0 ... 8 {
            let session = session(speech, id: id)
            events = []
            session.start()
            wait(until: { self.events.contains("noSpeech") })
        }
        XCTAssertEqual(speech.identified.count, 9)
        for (id, count) in [(8, 9), (1, 9), (0, 10)] {
            let session = session(speech, id: id)
            events = []
            session.start()
            wait(until: { self.events.contains("noSpeech") })
            XCTAssertEqual(speech.identified.count, count)
        }
    }

    func testLanguageIsSearchedInALongerPartBeforeGivingUp() {
        let speech = Speech()
        speech.languages = [nil, "xx"]
        let session = session(speech, duration: 200)
        session.start()
        wait(until: { self.events.contains("unsupported") })
        XCTAssertEqual(requests, [0 ..< 30, 0 ..< 90])
        XCTAssertEqual(speech.loads, [])
        withExtendedLifetime(session) {}
    }

    func testFailedPartIsTriedThreeTimes() {
        let speech = Speech()
        speech.succeeds = false
        let session = session(speech)
        session.start()
        wait(until: { self.events.contains("failed") })
        settle()
        XCTAssertEqual(speech.parts.count, 3)
        XCTAssertEqual(events.filter { $0 == "failed" }.count, 1)
        withExtendedLifetime(session) {}
    }

    func testUnrequestedCaptionsStaySilentWithoutModels() {
        let speech = Speech()
        speech.hasLanguageModel = false
        let session = session(speech, requested: false)
        session.start()
        settle()
        XCTAssertEqual(requests, [])
        XCTAssertEqual(events, [])
        withExtendedLifetime(session) {}
    }

    func testAnotherRecognitionPausesTheWork() {
        let speech = Speech()
        speech.isInterrupted = true
        let session = session(speech)
        session.start()
        settle()
        XCTAssertEqual(requests, [])
        speech.isInterrupted = false
        speech.revision.set(1)
        wait(until: { self.cues.last??.text == "Hello there" })
        withExtendedLifetime(session) {}
    }

    func testChangedRouteStartsOver() {
        let speech = Speech()
        let session = session(speech)
        session.start()
        wait(until: { self.cues.last??.text == "Hello there" })
        speech.modelKey = "better"
        speech.revision.set(1)
        wait(until: { speech.loads.count == 2 })
        wait(until: { speech.parts.count == 2 })
        withExtendedLifetime(session) {}
    }

    func testMovingToALaterTimeReadsItsPartFirst() {
        let speech = Speech()
        let session = session(speech, duration: 200)
        time = 100
        session.start()
        wait(until: { speech.parts.count >= 2 })
        XCTAssertEqual(Array(requests.prefix(3)), [0 ..< 30, 86.5 ..< 123.5, 116.5 ..< 153.5])
        withExtendedLifetime(session) {}
    }
}
