import XCTest
import LiveCaptionsContract

final class CaptionMessagesTests: XCTestCase {
    private let half = LiveCaptionsXPCInterface.encode([0.5])

    func testWordsAreSeparatedUnlessTheyJoin() {
        let words = [("Hello", false), ("there", false), (".", true)].map { CaptionWord(text: $0.0, start: 0, end: 0, join: $0.1) }
        XCTAssertEqual(CaptionText.join(words), "Hello there.")
    }

    func testTheLedgerAcceptsRepliesInOrderOnly() throws {
        var ledger = CaptionStreamLedger()
        let open = try XCTUnwrap(ledger.open(languages: "en"))
        XCTAssertNil(ledger.append(1, samples: [0]), "the helper hasn't opened the stream yet")
        XCTAssertEqual(ledger.receive(CaptionReply.accepted.encode(), answering: open), [])
        XCTAssertNil(ledger.append(1, samples: []))
        XCTAssertNil(ledger.append(1, samples: [Float](repeating: 0, count: LiveCaptionsXPCInterface.maximumAppendSamples + 1)))
        let first = try XCTUnwrap(ledger.append(1, samples: [0.5])), second = try XCTUnwrap(ledger.append(1, samples: [0.5]))
        XCTAssertEqual([first, second], [.append(1, sequence: 0, samples: half), .append(1, sequence: 1, samples: half)])
        XCTAssertEqual(ledger.receive(CaptionReply.transcript(1, sequence: 0, events: [.language("en")]).encode(), answering: first), [.language("en")])
        let finish = try XCTUnwrap(ledger.finish(1))
        XCTAssertNil(ledger.append(1, samples: [0.5]))
        XCTAssertNil(ledger.receive(CaptionReply.transcript(1, sequence: 2, events: []).encode(), answering: finish), "a reply is missing")
        XCTAssertNil(ledger.receive(CaptionReply.transcript(1, sequence: 1, events: []).encode(), answering: second))
        XCTAssertEqual(ledger.close(1), .close(1))
        XCTAssertEqual(ledger.count, 0)
    }

    func testTheLedgerDropsLateRepliesAndFreesTheStream() throws {
        var ledger = CaptionStreamLedger()
        let accepted = CaptionReply.accepted.encode()
        for id in 1 ... Int64(LiveCaptionsXPCInterface.maximumStreams) {
            XCTAssertEqual(ledger.receive(accepted, answering: try XCTUnwrap(ledger.open(languages: "en"))), [])
            XCTAssertTrue(ledger.isOpen(id))
        }
        XCTAssertNil(ledger.open(languages: "en"))
        let append = try XCTUnwrap(ledger.append(3, samples: [0.5]))
        XCTAssertEqual(ledger.close(3), .close(3))
        XCTAssertNil(ledger.receive(CaptionReply.transcript(3, sequence: 0, events: []).encode(), answering: append))
        XCTAssertNil(ledger.close(3))
        XCTAssertEqual(ledger.open(languages: "en"), .open(9, languages: "en"))
        for reply in [nil, Data(), CaptionReply.refused(.outOfOrder).encode()] {
            let id = try XCTUnwrap([1, 2, 4].first(where: ledger.isOpen))
            XCTAssertNil(ledger.receive(reply, answering: try XCTUnwrap(ledger.append(id, samples: [0.5]))))
            XCTAssertFalse(ledger.isOpen(id))
            XCTAssertNil(ledger.append(id, samples: [0.5]))
            XCTAssertEqual(ledger.close(id), .close(id))
        }
        ledger.reset()
        XCTAssertEqual(ledger.count, 0)
    }
}
