import XCTest
import LiveCaptionsContract

final class CaptionMessagesTests: XCTestCase {
    private let half = LiveCaptionsXPCInterface.encode([0.5])
    private let word = CaptionWord(text: "Привіт", start: 0.25, end: 0.5, join: true)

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
    }

    func testEventsKeepTheirOrderAndValues() throws {
        let events: [CaptionEvent] = [.language("uk"), .partial(open: [word], tail: [CaptionWord(text: "b", start: 1, end: 2, join: false)]), .commit([word, CaptionWord(text: "", start: 0, end: 0, join: false)]), .endOfTurn(at: 1.5, probability: 0.75)]
        let data = try XCTUnwrap(CaptionEventWire.encode(events))
        XCTAssertEqual(CaptionEventWire.decode(data), events)
        for count in 0 ..< data.count { XCTAssertNil(CaptionEventWire.decode(data.prefix(count))) }
        XCTAssertNil(CaptionEventWire.decode(data + [0]))
        XCTAssertEqual(CaptionEventWire.decode(try XCTUnwrap(CaptionEventWire.encode([]))), [])
    }

    func testEveryLimitIsTheSameHereAndInRust() {
        typealias Limits = LiveCaptionsXPCInterface
        func requests(_ extra: Int) -> [CaptionRequest] {
            [
                .beginLoad(recognizerBytes: Limits.maximumModelBytes + extra, voiceDetectorBytes: 1, threads: 1),
                .beginLoad(recognizerBytes: 1, voiceDetectorBytes: Limits.maximumVoiceDetectorBytes + extra, threads: 1),
                .beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: Limits.maximumThreads + Int32(extra)),
                .modelPart(.recognizer, offset: Limits.maximumModelBytes + extra, bytes: half),
                .modelPart(.recognizer, offset: 0, bytes: Data(count: CaptionRequest.maximumPartBytes + extra)),
                .open(1, languages: String(repeating: "e", count: Limits.maximumLanguagesLength + extra)),
                .append(1, sequence: 0, samples: Data(count: (Limits.maximumAppendSamples + extra) * 4)),
            ]
        }
        func events(_ extra: Int) -> [[CaptionEvent]] {
            [
                [.commit(Array(repeating: word, count: CaptionEventWire.maximumWords + extra))],
                [.commit([CaptionWord(text: String(repeating: "a", count: CaptionEventWire.maximumTextBytes + extra), start: 0, end: 0, join: false)])],
                Array(repeating: .language("en"), count: CaptionEventWire.maximumEvents + extra),
                [.commit([CaptionWord(text: String(repeating: "a", count: 4074 + extra), start: 0, end: 0, join: false)] + Array(repeating: CaptionWord(text: String(repeating: "a", count: 4083), start: 0, end: 0, join: false), count: 255))],
            ]
        }
        func languages(_ extra: Int) -> [CaptionReply] {
            [.languages(Array(repeating: "en", count: CaptionReply.maximumLanguages + extra)), .languages([String(repeating: "e", count: CaptionReply.maximumLanguageBytes + extra)])]
        }
        for request in requests(0) { XCTAssertEqual(request.encode().flatMap { CaptionRequest(request.operation, $0) }, request) }
        let misshapen: [CaptionRequest] = [
            .modelPart(.recognizer, offset: -1, bytes: half), .modelPart(.recognizer, offset: 0, bytes: Data()),
            .append(1, sequence: 0, samples: Data()), .append(1, sequence: 0, samples: Data(count: 5)), .append(-1, sequence: 0, samples: half),
        ]
        for request in requests(1) + misshapen { XCTAssertNil(request.encode(), "\(request.operation)") }
        for batch in events(0) { XCTAssertEqual(CaptionEventWire.encode(batch).flatMap(CaptionEventWire.decode), batch) }
        let endless: [[CaptionEvent]] = [[.endOfTurn(at: .nan, probability: 0)], [.commit([CaptionWord(text: "a", start: 0, end: .infinity, join: false)])]]
        for batch in events(1) + endless { XCTAssertNil(CaptionEventWire.encode(batch)) }
        for reply in languages(0) { XCTAssertEqual(reply.encode().flatMap { CaptionReply($0, answering: .finishLoad) }, reply) }
        for reply in languages(1) { XCTAssertNil(reply.encode().flatMap { CaptionReply($0, answering: .finishLoad) }) }
        XCTAssertEqual(Limits.decode(Data(count: Limits.maximumAppendSamples * 4))?.count, Limits.maximumAppendSamples)
        XCTAssertNil(Limits.decode(Data(count: (Limits.maximumAppendSamples + 1) * 4)))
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

    func testTrailingBytesAfterWholeSamplesRejectTheBlock() {
        let whole: [UInt8] = [0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x3f]
        XCTAssertEqual(LiveCaptionsXPCInterface.encode([1, 0.5]), Data(whole))
        XCTAssertEqual(LiveCaptionsXPCInterface.encode([]), Data())
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data()), [])
        XCTAssertEqual(LiveCaptionsXPCInterface.decode((Data([0xaa]) + whole).dropFirst()), [1, 0.5])
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(whole)), [1, 0.5])
        for extra in 1...3 {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(Data(whole + [UInt8](repeating: 0x3f, count: extra))), "\(extra)")
        }
    }
}
