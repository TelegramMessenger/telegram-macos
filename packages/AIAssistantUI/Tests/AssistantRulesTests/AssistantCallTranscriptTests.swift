import XCTest
@testable import AssistantRules

final class AssistantCallTranscriptTests: XCTestCase {
    private func journal(_ parts: [AssistantCallTranscript.Part], agent: Int? = 3, agentName: String? = "Notes") -> AssistantCallJournal {
        AssistantCallJournal(heading: "Call with \"Anna\"", started: Date(timeIntervalSince1970: 1_800_000_000.5), agent: agent, agentName: agentName, parts: parts)
    }

    private func read(_ json: String) -> AssistantCallJournal? {
        AssistantCallJournal(data: Data(json.utf8), now: Date(timeIntervalSince1970: 77))
    }

    func testWordsOfOneSpeakerShareALine() {
        XCTAssertEqual(AssistantCallTranscript.text([(0, "Anna", "Hi."), (7, "Anna", "Ready?"), (59.9, "Boris", "Yes."), (60, "Anna", "Good."), (3725, nil, "Bye."), (3800, nil, "Bye.")]),
                       "[00:00] Anna: Hi. Ready?\n[00:59] Boris: Yes.\n[01:00] Anna: Good.\n[62:05] Bye. Bye.")
        XCTAssertEqual(AssistantCallTranscript.text([]), "")
    }

    func testWordsThatArriveLateTakeTheirPlace() {
        XCTAssertEqual(AssistantCallTranscript.text([(14, "Anna", "three"), (0, "Anna", "one"), (7, "Boris", "two")]), "[00:00] Anna: one\n[00:07] Boris: two\n[00:14] Anna: three")
    }

    func testAJournalIsReadBack() throws {
        let parts: [AssistantCallTranscript.Part] = [(0, "Anna", "Привет\n\"you\""), (60, nil, "👋"), (90.25, "Boris", "")]
        let read = try XCTUnwrap(AssistantCallJournal(data: XCTUnwrap(journal(parts).data)))
        XCTAssertEqual(read.heading, "Call with \"Anna\"")
        XCTAssertEqual(read.started, Date(timeIntervalSince1970: 1_800_000_000.5))
        XCTAssertEqual(read.agent, 3)
        XCTAssertEqual(read.agentName, "Notes")
        XCTAssertEqual(read.parts.map(\.start), parts.map(\.start))
        XCTAssertEqual(read.parts.map(\.speaker), parts.map(\.speaker))
        XCTAssertEqual(read.parts.map(\.text), parts.map(\.text))
        XCTAssertNil(try XCTUnwrap(AssistantCallJournal(data: XCTUnwrap(journal([], agentName: nil).data))).agentName)
        XCTAssertNil(try XCTUnwrap(AssistantCallJournal(data: XCTUnwrap(journal([], agent: nil).data))).agent)
    }

    func testADamagedJournalKeepsWhatCanBeRead() throws {
        for json in ["", "{", "[]", "{}", "{\"agent\":3}"] { XCTAssertNil(read(json), json) }
        let bare = try XCTUnwrap(read("{\"agent\":3,\"heading\":\"Call\",\"parts\":7}"))
        XCTAssertEqual(bare.started, Date(timeIntervalSince1970: 77))
        XCTAssertNil(bare.agentName)
        XCTAssertNil(try XCTUnwrap(read("{\"agent\":\"3\",\"heading\":\"Call\"}")).agent)
        XCTAssertTrue(bare.parts.isEmpty)
        let partial = try XCTUnwrap(read("{\"agent\":3,\"heading\":\"Call\",\"started\":5,\"parts\":[{\"start\":9},{\"text\":\"a\",\"speaker\":null},{\"text\":\"b\",\"start\":8}]}"))
        XCTAssertEqual(partial.started, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(AssistantCallTranscript.text(partial.parts), "[00:00] a b")
        XCTAssertEqual(partial.parts.map(\.start), [0, 8])
    }

    func testTheLengthOfAnInterruptedCall() {
        for (start, minutes) in [(0, 1), (59.5, 1), (60, 2), (119, 2), (3600, 61)] { XCTAssertEqual(journal([(5, nil, ""), (start, nil, "")]).minutes, minutes, "\(start)") }
        XCTAssertEqual(journal([(120, nil, ""), (0, nil, "")]).minutes, 3)
        XCTAssertEqual(journal([]).minutes, 1)
    }

    func testOnlyJournalsOfOtherRunsAreInterrupted() throws {
        let live = AssistantCallJournal.fileName(try XCTUnwrap(UUID(uuidString: "0A0B0C0D-0000-4000-8000-00000000000F")))
        XCTAssertEqual(live, "call-in-progress-0a0b0c0d-0000-4000-8000-00000000000f.json")
        let names = ["store.json", "call-in-progress-b.json", live, "call-in-progress.json", "call-in-progress-a.json", "call-in-progress-c.tmp", "call-in-progress2.json", "old-call-in-progress-a.json"]
        XCTAssertEqual(AssistantCallJournal.interrupted(names, live: [live]), ["call-in-progress-a.json", "call-in-progress-b.json", "call-in-progress.json"])
        XCTAssertEqual(AssistantCallJournal.interrupted([live, "call-in-progress.json"], live: ["call-in-progress.json"]), [live])
    }
}
