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

    func testWordsAreSeparatedUnlessTheyJoin() {
        let words = [("Hello", false), ("there", false), (".", true)].map { CaptionWord(text: $0.0, start: 0, end: 0, join: $0.1) }
        XCTAssertEqual(CaptionText.join(words), "Hello there.")
    }

    func testRequestsKeepTheirValuesAndRejectEveryTruncation() throws {
        let requests: [CaptionRequest] = [
            .beginLoad(recognizerBytes: LiveCaptionsXPCInterface.maximumModelBytes, voiceDetectorBytes: 1, threads: 8),
            .modelPart(.voiceDetector, offset: 7, bytes: Data([1, 2, 3])), .finishLoad, .open(1, languages: "ru,en"),
            .append(.max, sequence: 3, samples: half), .finish(2, sequence: .max), .close(9), .release,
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
            (.accepted, .open(1, languages: "en")), (.accepted, .release), (.languages(["en", "ru"]), .finishLoad), (transcript, append), (transcript, .finish(1, sequence: 4)),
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

    func testACallCarriesItsSessionAndRejectsAForgedOne() throws {
        let call = CaptionCall(session: 0x0102_0304_0506_0708, request: .close(9)), data = try XCTUnwrap(call.encode())
        XCTAssertEqual(data, Data([1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 0, 0, 0, 0, 9]))
        XCTAssertEqual(CaptionCall(.close, data), call)
        for count in 0 ..< data.count { XCTAssertNil(CaptionCall(.close, data.prefix(count))) }
        XCTAssertNil(CaptionCall(.close, data + [0]))
        XCTAssertNil(CaptionCall(.close, Data(count: 8) + data.dropFirst(8)))
        XCTAssertNil(CaptionCall(session: 1, request: .close(-1)).encode())
    }

    func testSamplesDecodeFromAnExplicitLittleEndianFixture() {
        let rows: [(name: String, bytes: [UInt8], decoded: UInt32)] = [
            ("zero", [0x00, 0x00, 0x00, 0x00], 0x0000_0000),
            ("negative zero", [0x00, 0x00, 0x00, 0x80], 0x8000_0000),
            ("half", [0x00, 0x00, 0x00, 0x3f], 0x3f00_0000),
            ("negative three quarters", [0x00, 0x00, 0x40, 0xbf], 0xbf40_0000),
            ("one", [0x00, 0x00, 0x80, 0x3f], 0x3f80_0000),
            ("negative one", [0x00, 0x00, 0x80, 0xbf], 0xbf80_0000),
            ("smallest subnormal", [0x01, 0x00, 0x00, 0x00], 0x0000_0001),
            ("just above one", [0x01, 0x00, 0x80, 0x3f], 0x3f80_0000),
            ("just below negative one", [0x01, 0x00, 0x80, 0xbf], 0xbf80_0000),
            ("ten", [0x00, 0x00, 0x20, 0x41], 0x3f80_0000),
            ("lowest finite", [0xff, 0xff, 0x7f, 0xff], 0xbf80_0000),
            ("positive infinity", [0x00, 0x00, 0x80, 0x7f], 0x0000_0000),
            ("negative infinity", [0x00, 0x00, 0x80, 0xff], 0x0000_0000),
            ("quiet NaN", [0x00, 0x00, 0xc0, 0x7f], 0x0000_0000),
            ("signalling NaN", [0x01, 0x00, 0x80, 0x7f], 0x0000_0000),
            ("negative NaN", [0xff, 0xff, 0xff, 0xff], 0x0000_0000),
        ]
        for row in rows {
            XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(row.bytes))?.map(\.bitPattern), [row.decoded], row.name)
        }
        let decoded = LiveCaptionsXPCInterface.decode(Data(rows.flatMap(\.bytes)))
        XCTAssertEqual(decoded?.map(\.bitPattern), rows.map(\.decoded))
    }

    func testTrailingBytesAfterWholeSamplesRejectTheBlock() {
        let whole: [UInt8] = [0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x3f]
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(whole)), [1, 0.5])
        for extra in 1...3 {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(Data(whole + [UInt8](repeating: 0x3f, count: extra))), "\(extra)")
        }
    }

    func testTheLargestAppendDecodesEverySampleAndOneMoreIsRejected() {
        let limit = LiveCaptionsXPCInterface.maximumAppendSamples
        let body: [UInt8] = [0x00, 0x00, 0x40, 0xbf]
        let last: [UInt8] = [0x00, 0x00, 0x00, 0x3f]
        var largest = Data(Array(repeating: body, count: limit - 1).joined())
        largest.append(contentsOf: last)
        let decoded = LiveCaptionsXPCInterface.decode(largest)
        XCTAssertEqual(decoded?.count, limit)
        XCTAssertEqual(decoded?.dropLast().allSatisfy { $0 == -0.75 }, true)
        XCTAssertEqual(decoded?.last, 0.5)
        XCTAssertNil(LiveCaptionsXPCInterface.decode(largest + body))
        for extra in 1...3 {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(largest + [UInt8](repeating: 0x00, count: extra)), "\(extra)")
        }
    }
}
