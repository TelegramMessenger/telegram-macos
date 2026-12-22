import XCTest
import LiveCaptionsContract

final class CaptionMessagesTests: XCTestCase {
    private let half = LiveCaptionsXPCInterface.encode([0.5])
    private let word = CaptionWord(text: "Привіт", start: 0.25, end: 0.5, join: true)

    private func replacing(_ data: Data, _ index: Int, _ byte: UInt8) -> Data {
        var data = data
        data[data.startIndex + index] = byte
        return data
    }

    func testRequestsKeepTheirValuesAndRejectEveryTruncation() throws {
        let requests: [CaptionRequest] = [
            .beginLoad(recognizerBytes: LiveCaptionsXPCInterface.maximumModelBytes, voiceDetectorBytes: 1, threads: 8),
            .modelPart(.voiceDetector, offset: 7, bytes: Data([1, 2, 3])), .finishLoad, .open(1, languages: "ru,en"),
            .append(.max, sequence: 3, samples: half), .finish(2, sequence: .max), .close(9),
        ]
        XCTAssertEqual(Set(requests.map(\.operation)), Set(CaptionOperation.allCases))
        for request in requests {
            let data = try XCTUnwrap(request.encode())
            XCTAssertLessThanOrEqual(data.count, request.operation.maximumRequestBytes)
            XCTAssertEqual(CaptionRequest(request.operation, data), request)
            XCTAssertEqual(CaptionRequest(request.operation, (Data([9]) + data).dropFirst()), request)
            for count in 0 ..< data.count { XCTAssertNil(CaptionRequest(request.operation, data.prefix(count)), "\(request) \(count)") }
            XCTAssertNil(CaptionRequest(request.operation, data + [0]))
        }
        XCTAssertEqual(CaptionRequest.append(258, sequence: 1, samples: half).encode(), Data([0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0, 1, 0, 0, 0, 4, 0, 0, 0, 0x3f]))
    }

    func testRequestsOutsideTheBudgetsAreNeverSent() {
        let limit = LiveCaptionsXPCInterface.maximumAppendSamples * 4
        let requests: [CaptionRequest] = [
            .beginLoad(recognizerBytes: 0, voiceDetectorBytes: 1, threads: 1),
            .beginLoad(recognizerBytes: LiveCaptionsXPCInterface.maximumModelBytes + 1, voiceDetectorBytes: 1, threads: 1),
            .beginLoad(recognizerBytes: 1, voiceDetectorBytes: LiveCaptionsXPCInterface.maximumVoiceDetectorBytes + 1, threads: 1),
            .beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 0), .beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 9),
            .modelPart(.recognizer, offset: -1, bytes: half), .modelPart(.recognizer, offset: 0, bytes: Data()),
            .modelPart(.recognizer, offset: 0, bytes: Data(count: CaptionRequest.maximumPartBytes + 1)),
            .open(0, languages: "en"), .open(1, languages: ""), .open(1, languages: String(repeating: "e", count: 257)),
            .append(1, sequence: 0, samples: Data()), .append(1, sequence: 0, samples: Data(count: 5)), .append(1, sequence: 0, samples: Data(count: limit + 4)),
            .append(-1, sequence: 0, samples: half), .finish(0, sequence: 0), .close(-5),
        ]
        for request in requests { XCTAssertNil(request.encode(), "\(request)") }
        XCTAssertNotNil(CaptionRequest.append(1, sequence: 0, samples: Data(count: limit)).encode())
    }

    func testForgedRequestsAreRejected() throws {
        let part = try XCTUnwrap(CaptionRequest.modelPart(.recognizer, offset: 0, bytes: Data([1])).encode())
        XCTAssertNil(CaptionRequest(.modelPart, replacing(part, 0, 3)))
        XCTAssertNil(CaptionRequest(.modelPart, replacing(part, 5, 255)))
        let open = try XCTUnwrap(CaptionRequest.open(1, languages: "en").encode())
        XCTAssertNil(CaptionRequest(.open, replacing(open, 12, 0xff)))
        XCTAssertNil(CaptionRequest(.open, replacing(open, 0, 0x80)))
    }

    func testRepliesMustAnswerTheirRequest() throws {
        let append = CaptionRequest.append(1, sequence: 4, samples: half)
        let transcript = CaptionReply.transcript(1, sequence: 4, events: [.commit([word])])
        let pairs: [(CaptionReply, CaptionRequest)] = [
            (.accepted, .open(1, languages: "en")), (.languages(["en", "ru"]), .finishLoad), (transcript, append), (transcript, .finish(1, sequence: 4)),
            (.loadFailed("немає"), .finishLoad), (.refused(.outOfOrder), append),
        ]
        for (reply, request) in pairs {
            let data = try XCTUnwrap(reply.encode())
            XCTAssertEqual(CaptionReply(data, answering: request), reply)
            for count in 0 ..< data.count { XCTAssertNil(CaptionReply(data.prefix(count), answering: request)) }
            XCTAssertNil(CaptionReply(data + [0], answering: request))
        }
        let data = try XCTUnwrap(transcript.encode())
        for request in [.append(2, sequence: 4, samples: half), .append(1, sequence: 5, samples: half), .finish(1, sequence: 3), .close(1), .finishLoad] as [CaptionRequest] {
            XCTAssertNil(CaptionReply(data, answering: request), "\(request)")
        }
        XCTAssertNil(CaptionReply(try XCTUnwrap(CaptionReply.accepted.encode()), answering: append))
        XCTAssertNil(CaptionReply(try XCTUnwrap(CaptionReply.languages([""]).encode()), answering: .finishLoad))
        XCTAssertNil(CaptionReply(Data([4, 99]), answering: append))
    }

    func testALongFailureIsCutBetweenCharacters() throws {
        let reason = String(repeating: "й", count: 600)
        let reply = try XCTUnwrap(CaptionReply(try XCTUnwrap(CaptionReply.loadFailed(reason).encode()), answering: .finishLoad))
        XCTAssertEqual(reply, .loadFailed(String(repeating: "й", count: 512)))
    }

    func testEventsKeepTheirOrderAndValues() throws {
        let events: [CaptionEvent] = [.language("uk"), .partial(open: [word], tail: []), .commit([word, CaptionWord(text: "", start: 0, end: 0, join: false)]), .endOfTurn(at: 1.5, probability: 0.75)]
        let data = try XCTUnwrap(CaptionEventWire.encode(events))
        XCTAssertEqual(CaptionEventWire.decode(data), events)
        for count in 0 ..< data.count { XCTAssertNil(CaptionEventWire.decode(data.prefix(count))) }
        XCTAssertNil(CaptionEventWire.decode(data + [0]))
        XCTAssertEqual(CaptionEventWire.decode(try XCTUnwrap(CaptionEventWire.encode([]))), [])
    }

    func testEventsOutsideTheLimitsAreRejected() throws {
        func words(_ count: Int, text: Int = 0) -> [CaptionWord] {
            Array(repeating: CaptionWord(text: String(repeating: "a", count: text), start: 0, end: 0, join: false), count: count)
        }
        let limit = CaptionEventWire.maximumWords
        XCTAssertNotNil(CaptionEventWire.encode([.commit(words(limit))]))
        XCTAssertNil(CaptionEventWire.encode([.commit(words(1)), .partial(open: words(limit - 1), tail: words(1))]))
        XCTAssertNotNil(CaptionEventWire.encode([.commit(words(1, text: CaptionEventWire.maximumTextBytes))]))
        XCTAssertNil(CaptionEventWire.encode([.commit(words(1, text: CaptionEventWire.maximumTextBytes + 1))]))
        XCTAssertNil(CaptionEventWire.encode([.commit(words(300, text: 4000))]))
        XCTAssertNil(CaptionEventWire.encode(Array(repeating: .language("en"), count: CaptionEventWire.maximumEvents + 1)))
        for time in [Float.nan, .infinity] {
            XCTAssertNil(CaptionEventWire.encode([.endOfTurn(at: time, probability: 0)]))
            XCTAssertNil(CaptionEventWire.encode([.commit([CaptionWord(text: "a", start: 0, end: time, join: false)])]))
        }
        let join = try XCTUnwrap(CaptionEventWire.encode([.commit([word])]))
        XCTAssertNil(CaptionEventWire.decode(replacing(join, join.count - 1, 2)))
        XCTAssertNil(CaptionEventWire.decode(replacing(join, 4, 9)))
        XCTAssertNil(CaptionEventWire.decode(Data([255, 255, 255, 255, 1])))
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
