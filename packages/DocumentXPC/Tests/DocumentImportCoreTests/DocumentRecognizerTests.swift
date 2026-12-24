import DocumentImportCore
import DocumentRecords
import XCTest

final class DocumentRecognizerTests: XCTestCase {
    private typealias Kind = DocumentRecognition.Kind

    private enum Failure: Error { case text, qr }

    private final class Reader: DocumentReader {
        final class Session {
            let picture: String
            init(_ picture: String) { self.picture = picture }
        }

        private let lock = NSLock()
        private var log: [(kinds: [Kind], session: Session, isMain: Bool)] = []
        private(set) var cancelled: [Kind] = []
        var texts: [DocumentReader.Reading]? = [DocumentRecognizerTests.reading("words")]
        var codes: [DocumentReader.Reading]? = [DocumentRecognizerTests.reading("code")]
        var reads: (_ kinds: [Kind], _ picture: String) throws -> Void = { _, _ in }

        var calls: [(kinds: [Kind], session: Session, isMain: Bool)] { lock.lock(); defer { lock.unlock() }; return log }
        var cancellations: [() -> Void] { [{ self.cancelled.append(.text) }, { self.cancelled.append(.qr) }] }

        func open(_ picture: String) -> Session { Session(picture) }

        func read(_ kinds: [Kind], in session: Session) throws {
            lock.lock(); log.append((kinds, session, Thread.isMainThread)); lock.unlock()
            try reads(kinds, session.picture)
        }
    }

    private static func reading(_ text: String?, confidence: Float = 1, side: CGFloat = 0.5) -> DocumentReader.Reading {
        (text, confidence, CGPoint(x: 0, y: side), CGPoint(x: side, y: side), .zero, CGPoint(x: side, y: 0), CGRect(x: 0, y: 0, width: side, height: side))
    }

    private let recognizer = DocumentRecognizer(carrying: { $0 })

    private func cache(_ make: @escaping () -> Reader) -> DocumentRecognitionCache<Reader> { DocumentRecognitionCache(make: make) { _, _ in } }

    private func recognize(_ reader: Reader, _ mode: DocumentRecognitionMode, register: DocumentRecognizer.Register? = nil) throws -> [DocumentRecognition]? {
        try recognizer.recognize("picture", mode: mode, register: register, readers: cache { reader })
    }

    private func startOnBackground(_ body: @escaping () throws -> Void) -> XCTestExpectation {
        let done = expectation(description: "background")
        DispatchQueue.global().async {
            do { try body() } catch { XCTFail("\(error)") }
            done.fulfill()
        }
        return done
    }

    private func onBackground(_ body: @escaping () throws -> Void) { wait(for: [startOnBackground(body)], timeout: 10) }

    func testTheSecondPictureIsReadWhenTheFirstFailsOrIsInvalid() throws {
        func texts(_ preferred: String?, _ fallback: String?) throws -> (texts: [String]?, pictures: [String], readers: Int) {
            var pictures: [String] = [], readers = 0
            let cache = cache {
                readers += 1
                let reader = Reader()
                reader.reads = { _, picture in
                    pictures.append(picture)
                    if picture == "broken" { throw Failure.text }
                    reader.texts = picture == "invalid" ? nil : [Self.reading(picture)]
                }
                return reader
            }
            let values = try recognizer.recognize(preferred: { preferred }, fallback: { fallback }, mode: .text, progress: nil, register: nil, readers: { cache })
            return (values?.map(\.text), pictures, readers)
        }
        for (preferred, fallback, expected, pictures, readers) in [("a", "b", ["a"], ["a"], 1), ("broken", "b", ["b"], ["broken", "b"], 2), ("invalid", "b", ["b"], ["invalid", "b"], 1), (nil, "b", ["b"], ["b"], 1),
                                                                    ("invalid", "broken", nil, ["invalid", "broken"], 1), ("invalid", nil, nil, ["invalid"], 1), ("broken", "invalid", nil, ["broken", "invalid"], 2)] as [(String?, String?, [String]?, [String], Int)] {
            let result = try texts(preferred, fallback)
            XCTAssertEqual(result.texts, expected)
            XCTAssertEqual(result.pictures, pictures)
            XCTAssertEqual(result.readers, readers)
        }
        for (preferred, fallback) in [("broken", "broken"), ("broken", nil), (nil, "broken"), (nil, nil)] as [(String?, String?)] {
            XCTAssertThrowsError(try texts(preferred, fallback))
        }
    }

    func testTextAndCodesOverlapInTheirOwnSessionsOffTheMainThread() {
        let reader = Reader(), started = [Kind.text: DispatchSemaphore(value: 0), .qr: DispatchSemaphore(value: 0)]
        let carrying = NSLock()
        var carried = 0, finished = 0, caller: Thread?
        let recognizer = DocumentRecognizer { body in
            XCTAssertTrue(Thread.current === caller)
            return { carrying.lock(); carried += 1; carrying.unlock(); body(); finished += 1 }
        }
        reader.reads = { kinds, _ in
            let kind = kinds[0]
            if kind == .qr { carrying.lock(); XCTAssertEqual(carried, 1); carrying.unlock() }
            started[kind]?.signal()
            XCTAssertEqual(started[kind == .qr ? .text : .qr]?.wait(timeout: .now() + 5), .success)
        }
        onBackground { [self] in
            caller = Thread.current
            XCTAssertEqual(try recognizer.recognize("picture", mode: .textAndQR, readers: cache { reader })?.map(\.text), ["words", "code"])
            XCTAssertEqual(finished, 1)
        }
        XCTAssertEqual(Set(reader.calls.map(\.kinds)), [[.text], [.qr]])
        XCTAssertFalse(reader.calls[0].session === reader.calls[1].session)
        XCTAssertFalse(reader.calls.contains(where: \.isMain))
    }

    func testAFailedTextReadWaitsForTheCodesAndAFailedCodeReadKeepsTheText() {
        let reader = Reader(), textFailed = expectation(description: "text"), codesStarted = expectation(description: "codes")
        let release = DispatchSemaphore(value: 0)
        var isDone = false
        reader.reads = { kinds, _ in
            guard kinds == [.qr] else { textFailed.fulfill(); throw Failure.text }
            codesStarted.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
            isDone = true
        }
        let done = startOnBackground { [self] in
            XCTAssertThrowsError(try recognize(reader, .textAndQR)) { XCTAssertEqual($0 as? Failure, .text) }
            XCTAssertTrue(isDone)
        }
        wait(for: [textFailed, codesStarted], timeout: 5)
        release.signal()
        wait(for: [done], timeout: 5)

        reader.reads = { kinds, _ in if kinds == [.qr] { throw Failure.qr } }
        onBackground { [self] in XCTAssertEqual(try recognize(reader, .textAndQR)?.map(\.text), ["words"]) }
    }

    func testTheMainThreadReadsOneBatchAndRetriesItsPartsInTheSameSession() throws {
        let reader = Reader()
        var failing: [[Kind]] = []
        reader.reads = { kinds, _ in if failing.contains(kinds) { throw kinds == [.text] ? Failure.text : .qr } }
        func calls(_ mode: DocumentRecognitionMode, _ expected: [String]?) -> [[Kind]] {
            let start = reader.calls.count
            XCTAssertEqual(try? recognize(reader, mode)?.map(\.text), expected)
            let calls = reader.calls[start...]
            XCTAssertTrue(calls.allSatisfy { $0.session === calls.first?.session && $0.isMain })
            return calls.map(\.kinds)
        }
        XCTAssertEqual(calls(.text, ["words"]), [[.text]])
        XCTAssertEqual(calls(.qr, ["code"]), [[.qr]])
        XCTAssertEqual(calls(.textAndQR, ["words", "code"]), [[.qr, .text]])
        failing = [[.qr, .text]]
        XCTAssertEqual(calls(.textAndQR, ["words", "code"]), [[.qr, .text], [.qr], [.text]])
        failing = [[.qr, .text], [.qr]]
        XCTAssertEqual(calls(.textAndQR, ["words"]), [[.qr, .text], [.qr], [.text]])
        XCTAssertEqual(calls(.qr, nil), [[.qr]])
        failing = [[.qr, .text], [.text]]
        XCTAssertEqual(calls(.textAndQR, nil), [[.qr, .text], [.qr], [.text]])
        XCTAssertEqual(calls(.text, nil), [[.text]])
    }

    func testCancellationsAreRegisteredBeforeEveryReadAndClearedAfterTheResults() {
        func check(_ mode: DocumentRecognitionMode, fails: Bool) {
            let reader = Reader()
            var registered: [Int] = []
            reader.reads = { _, _ in
                XCTAssertEqual(registered, [2])
                if fails { throw Failure.text }
            }
            let values = try? recognize(reader, mode) { actions in
                registered.append(actions.count)
                actions.forEach { $0() }
                if actions.isEmpty { (reader.texts, reader.codes) = (nil, nil) }
            }
            XCTAssertEqual(values == nil, fails)
            XCTAssertEqual(registered, [2, 0])
            XCTAssertEqual(reader.cancelled, [.text, .qr])
        }
        for mode in [DocumentRecognitionMode.text, .qr, .textAndQR] {
            for fails in [false, true] {
                check(mode, fails: fails)
                onBackground { check(mode, fails: fails) }
            }
        }
    }

    func testConfidenceEmptyCodesAndInvalidGeometry() throws {
        let reader = Reader()
        reader.texts = [Self.reading("sure", confidence: 0.26), Self.reading("unsure", confidence: 0.25), Self.reading(nil), Self.reading("")]
        reader.codes = [Self.reading("weak", confidence: 0), Self.reading(""), Self.reading(nil)]
        let values = try XCTUnwrap(recognize(reader, .textAndQR))
        XCTAssertEqual(values.map(\.text), ["sure", "", "weak"])
        XCTAssertEqual(values.map(\.kind), [.text, .text, .qr])
        let corners = Self.reading("sure")
        XCTAssertEqual([values[0].topLeft, values[0].topRight, values[0].bottomLeft, values[0].bottomRight], [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight])
        XCTAssertEqual(values[0].boundingBox, corners.boundingBox)
        reader.codes = [Self.reading("outside", side: 1.2)]
        XCTAssertNil(try recognize(reader, .textAndQR))
        reader.codes = nil
        XCTAssertEqual(try recognize(reader, .qr)?.count, 0)
        reader.texts = nil
        XCTAssertNil(try recognize(reader, .text))
        XCTAssertNil(try recognize(reader, .textAndQR))
    }

    func testObservationLimitCountsTextAndCodesTogether() throws {
        let limit = DocumentLimits.maximumObservations, reader = Reader(), reading = Self.reading("x"), weak = Self.reading("x", confidence: 0)
        func count(_ mode: DocumentRecognitionMode, texts: [DocumentReader.Reading], codes: [DocumentReader.Reading]) throws -> Int? {
            (reader.texts, reader.codes) = (texts, codes)
            return try recognize(reader, mode)?.count
        }
        let full = Array(repeating: reading, count: limit)
        XCTAssertEqual(try count(.textAndQR, texts: full, codes: []), limit)
        XCTAssertNil(try count(.textAndQR, texts: full, codes: [reading]))
        XCTAssertNil(try count(.textAndQR, texts: full, codes: [Self.reading("")]))
        XCTAssertEqual(try count(.textAndQR, texts: full.dropLast() + [weak], codes: [reading]), limit)
        XCTAssertNil(try count(.text, texts: full + [weak], codes: []))
        XCTAssertEqual(try count(.qr, texts: full + [weak], codes: full), limit)
        XCTAssertNil(try count(.qr, texts: [], codes: full + [reading]))
        XCTAssertEqual(try count(.text, texts: full, codes: full), limit)
    }
}
