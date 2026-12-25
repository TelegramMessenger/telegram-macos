import XCTest
@testable import AssistantRules

final class AssistantLiveTranscriptTests: XCTestCase {
    private let live = AssistantLiveTranscript(.init(key: "call", title: "Call", started: Date(timeIntervalSince1970: 0)))
    private var lastId: Int32 = 0

    @discardableResult
    private func say(_ text: String, _ speaker: String = "Anna", at start: Double, for seconds: Double = 7) -> String {
        live.keep(text, speaker: speaker, start: start)
        let line = live.next(text, speaker: speaker, start: start, end: start + seconds)
        XCTAssertEqual(line.speaker, speaker)
        if line.id == nil { lastId += 1 }
        live.shown(line, id: line.id ?? lastId)
        return "\(line.id ?? lastId) \(line.text)"
    }

    func testTheNextWordsOfASpeakerContinueTheLine() {
        XCTAssertEqual(say("Hi.", at: 0), "1 Hi.")
        XCTAssertEqual(say("Ready?", at: 7), "1 Hi. Ready?")
        XCTAssertEqual(say("Go.", at: 33.9), "1 Hi. Ready? Go.")
        XCTAssertEqual(live.card.lines, 1)
        XCTAssertEqual(live.card.speakers, 1)
        XCTAssertEqual(say("Yes.", "Boris", at: 41), "2 Yes.")
        XCTAssertEqual(say("Good.", at: 48), "3 Good.")
        XCTAssertEqual(live.card.lines, 3)
        XCTAssertEqual(live.card.speakers, 2)
    }

    func testAPauseOrALongLineStartsANewOne() {
        say("Hi.", at: 0)
        XCTAssertEqual(say("Back.", at: 27), "2 Back.")
        XCTAssertEqual(say("Early.", at: 20), "2 Back. Early.")
        let long = String(repeating: "a", count: 1188)
        XCTAssertEqual(say(long, at: 27), "3 " + long)
        XCTAssertEqual(say(String(repeating: "b", count: 11), at: 34), "3 " + long + " " + String(repeating: "b", count: 11))
        XCTAssertEqual(say("", at: 41), "4 ")
    }

    func testAnotherChatStartsANewLine() {
        say("Hi.", at: 0)
        live.startNewLine()
        XCTAssertEqual(say("Ready?", at: 7), "2 Ready?")
    }

    func testALineThatWasDeletedGoesOnUnderItsNewNumber() {
        say("Hi.", at: 0)
        let line = live.next("Ready?", speaker: "Anna", start: 7, end: 14)
        XCTAssertEqual(line.id, 1)
        live.shown(line, id: 9)
        XCTAssertEqual(live.next("Go.", speaker: "Anna", start: 14, end: 21).id, 9)
        XCTAssertEqual(live.card.lines, 1)
    }

    func testTheAssistantGetsTheEndOfALongCall() {
        XCTAssertEqual(live.context, "")
        XCTAssertEqual(live.endedContext, "")
        let prefix = "[00:00] Anna: "
        live.keep(String(repeating: "a", count: 12000 - prefix.count), speaker: "Anna", start: 0)
        XCTAssertEqual(live.context.count, 12000)
        XCTAssertEqual(live.context, live.endedContext)
        live.keep("b", speaker: "Anna", start: 7)
        XCTAssertEqual(live.context, "…\n" + live.endedContext)
        XCTAssertEqual(live.endedContext.count, 12000)
        XCTAssertTrue(live.endedContext.hasPrefix("0:00] Anna: a"))
        XCTAssertTrue(live.endedContext.hasSuffix("a b"))
    }

    func testStopDrainsQueuedAndFinalChunksAfterUnlock() {
        let chunks = AssistantLiveTranscript.Chunks<String>()
        var locked = true
        var released = 0
        var chat: [String] = []
        func recognize(_ text: String) -> Bool {
            guard !locked else { return false }
            chat.append(say(text, at: Double(chat.count * 7)))
            return true
        }
        chunks.add("First.", process: recognize)
        var queued = ["Second."]
        func stop() { queued.append("Last.") }
        stop()
        live.card.ended = Date()
        let attachment = { [live] in live.endedContext }
        for chunk in queued { chunks.add(chunk, process: recognize) }
        chunks.finish(process: recognize) { released += 1 }
        XCTAssertEqual(attachment(), "")
        XCTAssertEqual(released, 0)
        locked = false
        chunks.resume(process: recognize)
        chunks.resume(process: recognize)
        XCTAssertEqual(chat, ["1 First.", "1 First. Second.", "1 First. Second. Last."])
        XCTAssertEqual(attachment(), "[00:00] Anna: First. Second. Last.")
        XCTAssertEqual(released, 1)
    }

    func testFinishRetriesDeferredAudioWhenAccessHasReturned() {
        let chunks = AssistantLiveTranscript.Chunks<String>()
        chunks.add("Goodbye.", process: { _ in false })
        var released = false
        chunks.finish(process: { text in
            self.say(text, at: 55)
            return true
        }) { released = true }
        XCTAssertEqual(live.endedContext, "[00:55] Anna: Goodbye.")
        XCTAssertTrue(released)
    }

    func testDetachingWhileLockedReleasesPendingAudio() {
        var released = false
        do {
            let chunks = AssistantLiveTranscript.Chunks<String>()
            chunks.add("Last.", process: { _ in false })
            chunks.finish(process: { _ in false }) { released = true }
            withExtendedLifetime(chunks) { XCTAssertFalse(released) }
        }
        XCTAssertTrue(released)
    }

    func testTheLastWordsReachTheAssistantAfterTheCall() {
        live.card.ended = Date(timeIntervalSince1970: 60)
        XCTAssertEqual(live.endedContext, "")
        say("See you on Friday.", at: 55)
        XCTAssertEqual(live.endedContext, "[00:55] Anna: See you on Friday.")
        XCTAssertEqual(live.card.lines, 1)
        XCTAssertEqual(live.card.speakers, 1)
        XCTAssertTrue(live.card.data.contains("\"state\":\"ended\""))
    }
}
