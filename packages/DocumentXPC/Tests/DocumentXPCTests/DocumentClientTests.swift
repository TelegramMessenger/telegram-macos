import AppKit
import DocumentRecords
import PlatformServices
import XCTest
@testable import DocumentXPC

final class DocumentClientTests: XCTestCase {
    private func recognize(_ client: DocumentClient, _ image: CGImage, _ mode: DocumentRecognitionMode = .text) -> [DocumentRecognition]? {
        awaitCallback { client.recognize(image: image, mode: mode, completion: $0) }
    }

    private func delayed(_ seconds: TimeInterval) -> FakeDocumentHelper {
        FakeDocumentHelper { _, request, reply in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { reply(FakeDocumentHelper.healthy(request)) }
        }
    }

    func testEveryRequestReachesTheHelperWithItsParametersAndCompletesOffTheMainThread() throws {
        let helper = FakeDocumentHelper(), client = helper.client()
        let image = try makeTestImage(width: 5, height: 3)
        XCTAssertNotNil(naturalPDF(client, "pdf", page: 0, includeText: false))
        XCTAssertNotNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-1".utf8), completion: $0) } as DocumentPDFPage?)
        XCTAssertNotNil(richText(client, "rtf"))
        let lockdown = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "{host}")
        for (arriving, display) in [(false, true), (true, true), (false, false)] {
            XCTAssertEqual(awaitCallback { client.importInlineMarkdown(data: Data("md".utf8), arriving: arriving, display: display, lockdown: display ? lockdown : nil, completion: $0) }?.text, "ok")
        }
        XCTAssertEqual(awaitCallback { client.parseContact(data: Data("card".utf8), completion: $0) }?.givenName, "Alice")
        XCTAssertNotNil(recognize(client, image, .textAndQR))
        XCTAssertNil(awaitCallback { client.liftSubject(image: image, point: CGPoint(x: 0.25, y: 0.75), completion: $0) } as DocumentLiftedSubject?)
        let onMain: Bool = awaitCallback { done in client.importSanitizedText(data: Data("x".utf8), format: .html) { _ in done(Thread.isMainThread) } }
        XCTAssertFalse(onMain)
        XCTAssertEqual(helper.requests.map(\.kind), [
            .naturalPDF(page: 0, includeText: false), .receivedPDF, .text(.sanitizedRTF, nil), .text(.inlineMarkdown, lockdown), .text(.streamingMarkdown, lockdown),
            .text(.outgoingMarkdown, nil), .native(.contact), .recognize(.textAndQR, reportsProgress: false), .liftSubject(CGPoint(x: 0.25, y: 0.75)), .text(.sanitizedHTML, nil),
        ])
        XCTAssertEqual(helper.requests[7].surface.map { [$0.width, $0.height] }, [5, 3])
        XCTAssertEqual(client.requests.usage.count, 0)
        XCTAssertEqual(client.requests.usage.bytes, 0)
        XCTAssertEqual(client.messages.usage.count, 0)
    }

    func testRecognitionPixelsArriveUnchangedInBothChannelOrders() throws {
        for bgra in [false, true] {
            let image = try makeTestImage(width: 129, height: 65, bgra: bgra) { context in
                context.setFillColor(CGColor(srgbRed: 0.7, green: 0.2, blue: 0.9, alpha: 0.4))
                context.fill(CGRect(x: 0, y: 0, width: 60, height: 65))
            }
            let helper = FakeDocumentHelper()
            XCTAssertNotNil(recognize(helper.client(), image))
            let surface = try XCTUnwrap(helper.requests.first?.surface)
            XCTAssertEqual(surface.pixelFormat, bgra ? 0x42475241 : 0x52474241)
            XCTAssertEqual(try normalizeRGBA(XCTUnwrap(DocumentLimits.image(surface, colorSpace: CGColorSpaceCreateDeviceRGB()))), try normalizeRGBA(image))
        }
    }

    func testACrashPoisonsTheSourceAcrossFormatsModesClientsAndRestarts() throws {
        let image = try makeTestImage(width: 4, height: 4)
        let lockdown = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "{host}")
        let source = Data("fatal bytes".utf8)
        typealias Attempt = (DocumentClient) -> Bool
        let markdown: Attempt = { client in self.awaitCallback { client.importInlineMarkdown(data: source, arriving: true, lockdown: lockdown, completion: $0) } != nil }
        let rtf: Attempt = { self.richText($0, "fatal bytes") != nil }
        let html: Attempt = { self.richText($0, "fatal bytes", .html) != nil }
        let natural: Attempt = { self.naturalPDF($0, "fatal bytes", page: 0) != nil }
        let laterPage: Attempt = { self.naturalPDF($0, "fatal bytes", page: 1, includeText: false) != nil }
        let favicon: (CGFloat) -> Attempt = { side in { client in
            let loader = DocumentImageImport(faviconSize: CGSize(width: side, height: side), scale: 1, allowSVG: side > 20, client: client)
            return self.awaitCallback { loader.load(.data(source), completion: $0) } != nil
        } }
        let wallpaper: Attempt = { client in self.awaitCallback { client.wallpaperSVG(data: source, size: CGSize(width: 64, height: 64), render: false, completion: $0) } != nil }
        let vision: (DocumentRecognitionMode) -> Attempt = { mode in { self.recognize($0, image, mode) != nil } }
        let attempts: [(Attempt, Attempt)] = [(markdown, rtf), (rtf, html), (html, markdown), (laterPage, natural), (favicon(20), natural), (natural, favicon(40)), (favicon(20), favicon(40)),
                                              (wallpaper, natural), (natural, wallpaper), (vision(.text), vision(.textAndQR))]
        for (index, (first, second)) in attempts.enumerated() {
            let file = try makeTempPoisonFile(prefix: "crash-poison")
            let helper = FakeDocumentHelper.first(.blamedCrash)
            let crashing = helper.client(poisonFile: file), living = helper.client(poisonFile: file)
            XCTAssertFalse(first(crashing), "\(index)")
            XCTAssertFalse(second(crashing), "\(index)")
            XCTAssertFalse(second(living), "\(index)")
            XCTAssertFalse(second(helper.client(poisonFile: file)), "\(index)")
            XCTAssertEqual(helper.calls, 1, "\(index)")
            XCTAssertNotNil(richText(living, "healthy"), "\(index)")
            XCTAssertEqual(helper.calls, 2, "\(index)")
        }
    }

    func testAPassportCrashIsKeyedByItsPixelsAndModel() throws {
        let file = try makeTempPoisonFile(prefix: "passport-poison")
        let helper = FakeDocumentHelper.first(.blamedCrash)
        let image = try makeTestImage(width: 71, height: 41), other = try makeTestImage(width: 72, height: 41)
        func parse(_ client: DocumentClient, _ model: String, _ image: CGImage) -> Data? {
            awaitCallback { client.parseNative(data: Data(model.utf8), kind: .passport, image: image, decode: { $0 }, completion: $0) }
        }
        XCTAssertNil(parse(helper.client(poisonFile: file), "model", image))
        let restarted = helper.client(poisonFile: file)
        XCTAssertNil(parse(restarted, "model", image))
        XCTAssertEqual(helper.calls, 1)
        XCTAssertNotNil(parse(restarted, "updated model", image))
        XCTAssertNotNil(parse(restarted, "model", other))
        XCTAssertEqual(helper.calls, 3)
    }

    func testARejectionPoisonsOnlyThatRequest() {
        for answer in [HeadlessIsolatedHelpers.Answer.failure(.malformedInput), FakeDocumentHelper.bulk(Data([1, 2, 3]))] {
            let helper = FakeDocumentHelper.first(answer), client = helper.client()
            XCTAssertNil(richText(client, "same bytes", .rtfd))
            XCTAssertNil(richText(client, "same bytes", .rtfd))
            XCTAssertEqual(helper.calls, 1)
            XCTAssertNotNil(richText(client, "same bytes", .rtf))
            XCTAssertEqual(helper.calls, 2)
        }
        let pages = FakeDocumentHelper.first(.failure(.malformedInput)), client = pages.client()
        XCTAssertNil(naturalPDF(client, "single page", page: 1))
        XCTAssertNotNil(naturalPDF(client, "single page", page: 0))
        XCTAssertEqual(pages.calls, 2)
    }

    func testOnlyCrashesHangsAndRejectionsPoison() {
        let outcomes: [(IsolatedServiceError, Bool)] = [
            (.crashed, true), (.timeLimitExceeded, true), (.invalidReply, true), (.rejected(.malformedInput), true), (.rejected(.internalError), false), (.rejected(.resourceLimit), false),
            (.connectionLost, false), (.deadlineExceeded, false), (.unavailable, false), (.overloaded, false), (.protocolViolation(.truncated), false),
        ]
        for (error, poisons) in outcomes {
            let service = FailingDocumentService(error), client = DocumentClient { service }
            XCTAssertNil(richText(client, "same"))
            XCTAssertNil(richText(client, "same"))
            XCTAssertEqual(service.calls.current, poisons ? 1 : 2, "\(error)")
            XCTAssertNil(richText(client, "same", .html))
            XCTAssertEqual(service.calls.current, [.crashed, .timeLimitExceeded].contains(error) ? 1 : poisons ? 2 : 3, "\(error)")
            XCTAssertEqual(client.requests.usage.count, 0)
        }
    }

    func testAKilledHelperFailsOnlyItsRequestAndTheSameBytesWorkNext() {
        let held = Locked<FakeDocumentHelper.Reply?>(nil)
        let helper = FakeDocumentHelper { call, request, reply in
            if call == 1 { held.withLock { $0 = reply } } else { reply(FakeDocumentHelper.healthy(request)) }
        }
        let client = helper.client()
        let lost = expectation(description: "in-flight request fails"), waiting = expectation(description: "waiting request survives")
        client.importSanitizedText(data: Data("same".utf8), format: .rtf) { XCTAssertNil($0); lost.fulfill() }
        awaitTrue("first request runs") { held.current != nil }
        client.importSanitizedText(data: Data("other".utf8), format: .rtf) { XCTAssertNotNil($0); waiting.fulfill() }
        held.current?(.crash)
        wait(for: [lost, waiting], timeout: 3)
        XCTAssertNotNil(richText(client, "same"))
        XCTAssertEqual(helper.calls, 3)
        XCTAssertEqual(helper.launches, 2)
    }

    func testCancelledRequestsStaySilentAndGiveTheirRoomBack() {
        let held = Locked<FakeDocumentHelper.Reply?>(nil)
        let helper = FakeDocumentHelper { call, request, reply in
            if call == 1 { held.withLock { $0 = reply } } else { reply(FakeDocumentHelper.healthy(request)) }
        }
        let client = helper.client()
        let running = client.importSanitizedText(data: Data("running".utf8), format: .rtf) { _ in XCTFail("running request delivered") }
        awaitTrue("running") { held.current != nil }
        client.importSanitizedText(data: Data("queued".utf8), format: .rtf) { _ in XCTFail("queued request delivered") }.cancel()
        running.cancel()
        held.current?(FakeDocumentHelper.bulk(DocumentWire.encode(DocumentAttributedText(text: "late", runs: []))))
        XCTAssertNotNil(richText(client, "healthy"))
        XCTAssertEqual(helper.calls, 2)
        XCTAssertEqual(helper.launches, 1)
        awaitTrue("room returned") { client.requests.usage == (0, 0) }
    }

    func testDocumentsAreBoundedAndEveryChatMessageIsStillFormatted() {
        let documents = delayed(0.005), bounded = documents.client()
        let resolved = expectation(description: "every document resolves")
        resolved.expectedFulfillmentCount = 40
        for index in 0 ..< 40 { bounded.importSanitizedText(data: Data("work \(index)".utf8), format: .rtf) { _ in resolved.fulfill() } }
        XCTAssertLessThanOrEqual(bounded.requests.usage.count, DocumentLimits.maximumQueued)
        wait(for: [resolved], timeout: 5)
        XCTAssertLessThanOrEqual(documents.calls, 40)
        XCTAssertGreaterThanOrEqual(documents.calls, DocumentLimits.maximumQueued)
        XCTAssertEqual(bounded.requests.usage.count, 0)

        let messages = delayed(0.001), chat = messages.client()
        let formatted = expectation(description: "every message formats")
        formatted.expectedFulfillmentCount = 128
        for index in 0 ..< 128 { chat.importInlineMarkdown(data: Data("reply \(index)".utf8)) { XCTAssertEqual($0?.text, "ok"); formatted.fulfill() } }
        wait(for: [formatted], timeout: 10)
        XCTAssertEqual(messages.calls, 128)
        XCTAssertEqual(chat.messages.usage.count, 0)
    }

    func testOversizedAndEmptyInputsNeverReachTheHelper() throws {
        let helper = FakeDocumentHelper(), client = helper.client()
        XCTAssertNil(awaitCallback { client.renderPDFNatural(data: Data(), completion: $0) } as DocumentPDFPage?)
        XCTAssertNil(awaitCallback { client.renderPDFNatural(data: Data([1]), page: -1, completion: $0) } as DocumentPDFPage?)
        XCTAssertNil(awaitCallback { client.importSanitizedText(data: Data(count: DocumentTextPolicy.maximumInputBytes + 1), format: .rtf, completion: $0) } as DocumentAttributedText?)
        XCTAssertNil(awaitCallback { client.parseContact(data: Data(count: DocumentLimits.maximumContactBytes + 1), completion: $0) } as DocumentContact?)
        XCTAssertNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("not a document".utf8), completion: $0) } as DocumentPDFPage?)
        XCTAssertNil(awaitCallback { client.importInlineMarkdown(data: Data([65]), lockdown: .init(imageWithAlt: String(repeating: "x", count: 5000), image: ""), completion: $0) } as DocumentInlineMarkdown?)
        let wide = try makeTestImage(width: DocumentSubjectWire.maximumSide + 1, height: 4)
        XCTAssertNil(awaitCallback { client.liftSubject(image: wide, point: nil, completion: $0) } as DocumentLiftedSubject?)
        XCTAssertEqual(helper.calls, 0)
        XCTAssertEqual(client.requests.usage.count, 0)
    }

    func testOneImageIsStagedAtATimeAndItsMemoryIsReleased() throws {
        let held = Locked<[FakeDocumentHelper.Reply]>([])
        let helper = FakeDocumentHelper(.documentRecognition) { _, _, reply in held.withLock { $0.append(reply) } }
        let client = FakeDocumentHelper().client(recognition: helper)
        let done = expectation(description: "both recognized")
        done.expectedFulfillmentCount = 2
        weak var second: CGImage?
        try autoreleasepool {
            let images = try [makeTestImage(width: 9), makeTestImage(width: 10)]
            second = images[1]
            for image in images { client.recognize(image: image, mode: .text) { XCTAssertNotNil($0); done.fulfill() } }
        }
        awaitTrue("first image staged") { held.current.count == 1 }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(helper.calls, 1)
        let answer = FakeDocumentHelper.bulk(DocumentWire.encode([DocumentRecognition]()))
        held.current[0](answer)
        awaitTrue("second image staged") { held.current.count == 2 }
        held.current[1](answer)
        wait(for: [done], timeout: 3)
        awaitTrue("pixels released") { second == nil }
        XCTAssertEqual(client.requests.usage.bytes, 0)
    }

    func testRecognitionLiftingAndDocumentsRunIndependently() throws {
        let held = Locked<FakeDocumentHelper.Reply?>(nil)
        let recognition = FakeDocumentHelper(.documentRecognition) { _, request, reply in
            if request.operation == .recognize { held.withLock { $0 = reply } } else { reply(FakeDocumentHelper.healthy(request)) }
        }
        let documents = FakeDocumentHelper(), client = documents.client(recognition: recognition)
        let image = try makeTestImage()
        let recognized = expectation(description: "recognized")
        client.recognize(image: image, mode: .text) { XCTAssertNotNil($0); recognized.fulfill() }
        awaitTrue("recognition runs") { held.current != nil }
        XCTAssertNotNil(naturalPDF(client, "pdf"))
        XCTAssertNil(awaitCallback { client.liftSubject(image: image, point: nil, completion: $0) } as DocumentLiftedSubject?)
        XCTAssertEqual(recognition.requests.map(\.operation), [.recognize, .liftSubject])
        held.current?(FakeDocumentHelper.bulk(DocumentWire.encode([DocumentRecognition]())))
        wait(for: [recognized], timeout: 3)
        XCTAssertEqual([documents.launches, recognition.launches], [1, 1])
    }

    func testProgressIsRequestedOnlyWhenObserved() throws {
        let helper = FakeDocumentHelper(), client = helper.client(), image = try makeTestImage()
        XCTAssertNotNil(recognize(client, image))
        XCTAssertNotNil(awaitCallback { client.recognize(image: image, mode: .qr, progress: { _ in }, completion: $0) } as [DocumentRecognition]?)
        XCTAssertEqual(helper.requests.map(\.kind), [.recognize(.text, reportsProgress: false), .recognize(.qr, reportsProgress: true)])
    }

    func testContactPreviewsAreCachedAndAParserCrashIsNotRetried() {
        let helper = FakeDocumentHelper(), client = helper.client()
        for _ in 0 ..< 2 { XCTAssertEqual(awaitCallback { client.parseContact(vCard: "card", completion: $0) }?.givenName, "Alice") }
        XCTAssertEqual(helper.calls, 1)
        helper.answer { _, _, reply in reply(.blamedCrash) }
        for _ in 0 ..< 2 { XCTAssertNil(awaitCallback { client.parseContact(vCard: "fatal card", completion: $0) } as DocumentContact?) }
        XCTAssertEqual(helper.calls, 2)
        helper.answer { _, _, reply in reply(FakeDocumentHelper.bulk(DocumentWire.encode(FakeDocumentHelper.contact("Bob")))) }
        XCTAssertEqual(awaitCallback { client.parseContact(vCard: "next card", completion: $0) }?.givenName, "Bob")
    }

    func testAnUnreadableLedgerStillServesHealthyDocuments() throws {
        let obstruction = try makeTempPoisonFile(prefix: "poison-obstructed")
        try Data([1]).write(to: obstruction)
        let helper = FakeDocumentHelper(), client = helper.client(poisonFile: obstruction.appendingPathComponent("poison.bin"))
        XCTAssertNotNil(richText(client, "healthy"))
        helper.answer { _, _, reply in reply(.blamedCrash) }
        XCTAssertNil(richText(client, "fatal"))
        helper.answer(nil)
        XCTAssertNil(richText(client, "fatal"))
        XCTAssertEqual(helper.calls, 2)

        let locked = try makeTempPoisonFile(prefix: "poison-locked")
        _ = DocumentFailurePolicy(file: locked)
        try withExclusiveSQLiteLock(file: locked) { release in
            let helper = FakeDocumentHelper.first(.blamedCrash), client = helper.client(poisonFile: locked)
            XCTAssertNil(richText(client, "pending"))
            XCTAssertNil(richText(client, "pending", .html))
            release()
            XCTAssertNil(richText(client, "pending"))
            XCTAssertNil(richText(helper.client(poisonFile: locked), "pending", .rtfd))
            XCTAssertEqual(helper.calls, 1)
        }
    }
}
