import DocumentRecords
import IOSurface
import IsolatedBulk
@testable import PlatformServices
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentHostileMessageTests: XCTestCase {
    private typealias Answer = HeadlessIsolatedHelpers.Answer

    private func surface(_ width: Int = 8, _ height: Int = 8) throws -> DocumentSurface { try XCTUnwrap(DocumentLimits.makeSurface(width: width, height: height)) }

    private func requests() throws -> [DocumentRequest] {
        [DocumentRequest(.warmUp([.pdf, .text])), DocumentRequest(.warmUp(.subject)), DocumentRequest(.receivedPDF, data: Data("%PDF".utf8)), DocumentRequest(.naturalPDF(page: 3, includeText: true), data: Data([1, 2])),
         DocumentRequest(.text(.inlineMarkdown, .init(imageWithAlt: "{alt}", image: "{host}")), data: Data("md".utf8)), DocumentRequest(.text(.sanitizedRTF, nil), data: Data("rtf".utf8)),
         DocumentRequest(.native(.contact), data: Data("card".utf8)), DocumentRequest(.native(.favicon), data: Data("icon".utf8)),
         try DocumentRequest(.recognize(.textAndQR, reportsProgress: true), surface: surface()),
         try DocumentRequest(.liftSubject(CGPoint(x: 0.5, y: 1)), data: XCTUnwrap(DocumentSubjectWire.transport(nil)).data, surface: surface())]
    }

    func testRequestsSurviveTheTripAndEveryTruncationOrTrailingByteIsRefused() throws {
        for request in try requests() {
            let message = try XCTUnwrap(request.message), id = request.operation.id
            let decoded = try XCTUnwrap(DocumentRequest(message, as: id))
            XCTAssertEqual(decoded.kind, request.kind)
            XCTAssertEqual(decoded.copyData(), request.copyData())
            XCTAssertEqual(decoded.surface?.width, request.surface?.width)
            let parts = try XCTUnwrap(IsolatedBulkMessage(message)), data = parts.copyBytes() ?? Data()
            for length in 0 ..< parts.head.count {
                XCTAssertNil(DocumentRequest(IsolatedMessage(head: Data(parts.head.prefix(length)), bulk: data, surface: request.surface), as: id), "\(request.kind) \(length)")
            }
            XCTAssertNil(DocumentRequest(IsolatedMessage(head: Data(parts.head) + Data([0]), bulk: data, surface: request.surface), as: id), "\(request.kind)")
            for operation in DocumentOperation.allCases where operation != request.operation {
                XCTAssertNotEqual(DocumentRequest(message, as: operation.id)?.kind, request.kind)
            }
            for length in 0 ..< message.data.count {
                _ = DocumentRequest(IsolatedMessage(Data(message.data.prefix(length)), attachments: message.attachments), as: id)
            }
        }
    }

    func testRequestsOutsideTheirLimitsAreRefusedOnBothSides() throws {
        let color = try XCTUnwrap(DocumentSubjectWire.transport(nil)).data
        let refused: [DocumentRequest] = [
            DocumentRequest(.warmUp([.pdf, .subject])), DocumentRequest(.warmUp(DocumentWarmupParts(rawValue: 64))), DocumentRequest(.warmUp(.pdf), data: Data([1])),
            DocumentRequest(.receivedPDF), DocumentRequest(.receivedPDF, data: Data(count: DocumentLimits.maximumInputBytes + 1)), try DocumentRequest(.receivedPDF, data: Data([1]), surface: surface()),
            DocumentRequest(.naturalPDF(page: -1, includeText: false), data: Data([1])), DocumentRequest(.naturalPDF(page: Int(Int32.max) + 1, includeText: false), data: Data([1])),
            DocumentRequest(.text(.sanitizedHTML, nil), data: Data(count: DocumentTextPolicy.maximumInputBytes + 1)), DocumentRequest(.text(.rtf, nil), data: Data([1])),
            DocumentRequest(.text(.sanitizedMarkdown, nil), data: Data([1])), DocumentRequest(.text(.outgoingMarkdown, .init(imageWithAlt: "a", image: "b")), data: Data([1])),
            DocumentRequest(.native(.contact), data: Data(count: DocumentLimits.maximumContactBytes + 1)),
            try DocumentRequest(.native(.favicon), data: Data([1]), surface: surface()), DocumentRequest(.recognize(.text, reportsProgress: false)),
            try DocumentRequest(.recognize(.text, reportsProgress: false), data: Data([1]), surface: surface()), DocumentRequest(.liftSubject(nil), data: color),
            try DocumentRequest(.liftSubject(nil), surface: surface()), try DocumentRequest(.liftSubject(CGPoint(x: 1.5, y: 0)), data: color, surface: surface()),
            try DocumentRequest(.liftSubject(CGPoint(x: CGFloat.nan, y: 0)), data: color, surface: surface()),
            try DocumentRequest(.liftSubject(nil), data: color, surface: surface(4, DocumentSubjectWire.maximumSide + 1)),
            try DocumentRequest(.liftSubject(nil), data: Data(count: DocumentSubjectWire.maximumColorSpaceBytes + 1), surface: surface()),
        ]
        for request in refused {
            XCTAssertFalse(request.isValid, "\(request.kind)")
            XCTAssertNil(request.message, "\(request.kind)")
        }

        func head(_ body: (inout IsolatedWriter) -> Void) -> Data {
            var writer = IsolatedWriter()
            body(&writer)
            return writer.data
        }
        let forged: [(DocumentOperation, Data, Data, DocumentSurface?)] = [
            (.warmUp, head { $0.put(Int32(16)) }, Data(), nil), (.warmUpSubject, head { $0.put(Int32(1)) }, Data(), nil), (.warmUp, head { $0.put(Int32(-1)) }, Data(), nil),
            (.naturalPDF, head { $0.put(Int32(-1)); $0.put(true) }, Data([1]), nil), (.text, head { $0.put(Int32(99)); $0.put(false) }, Data([1]), nil),
            (.text, head { $0.put(DocumentTextFormat.inlineMarkdown.rawValue); $0.put(true); $0.put(String(repeating: "x", count: 4097)); $0.put("") }, Data([1]), nil),
            (.native, head { $0.put(Int32(6)) }, Data([1]), nil),
            (.native, head { $0.put(Int32(8)) }, Data([1]), nil),
            (.native, head { $0.put(Int32(7)) }, Data([1]), nil), (.native, head { $0.put(Int32(3)) }, Data([1]), nil), (.native, head { $0.put(Int32(0)) }, Data([1]), nil), (.recognize, head { $0.put(Int32(4)); $0.put(false) }, Data(), try surface()),
            (.liftSubject, head { $0.put(true); $0.put(Double.nan); $0.put(0.5) }, color, try surface()), (.liftSubject, head { $0.put(true); $0.put(Double.infinity); $0.put(0.5) }, color, try surface()),
        ]
        for (operation, head, bulk, surface) in forged {
            XCTAssertNil(DocumentRequest(IsolatedMessage(head: head, bulk: bulk, surface: surface), as: operation.id), "\(operation) \(Array(head))")
        }
        XCTAssertNil(DocumentRequest(IsolatedMessage(Data()), as: IsolatedOperationID(rawValue: 99)))
        let odd = try XCTUnwrap(IOSurface(properties: [.width: 8, .height: 8, .bytesPerElement: 1, .bytesPerRow: 64, .pixelFormat: 0x52474241]))
        XCTAssertNil(DocumentRequest(.recognize(.text, reportsProgress: false), surface: odd).message)
    }

    func testAHostileReplyIsRefusedOncePoisonsItsRequestAndTheNextDocumentWorks() throws {
        let image = try makeTestImage()
        let extra = try surface()
        let truncated: (Data?) -> Data = { Data(($0 ?? Data()).dropLast()) }
        let text = DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])), contact = DocumentWire.encode(FakeDocumentHelper.contact())
        let page = FakeDocumentHelper.naturalPage()
        func carrying(_ data: Data?) -> Answer { .uncheckedMessage(IsolatedMessage(head: Data(), bulk: data ?? Data(), surface: extra)) }
        func forged(_ metadata: DocumentPDFMetadata, _ surface: DocumentSurface) throws -> Answer {
            .uncheckedMessage(DocumentReply.picture(try XCTUnwrap(DocumentWire.encode(metadata)), surface: surface))
        }
        typealias Call = (DocumentClient) -> Bool
        let natural: Call = { self.naturalPDF($0, "same") != nil }
        let received: Call = { client in self.awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-same".utf8), completion: $0) } as DocumentPDFPage? != nil }
        let rich: Call = { self.richText($0, "same") != nil }
        let card: Call = { client in self.awaitCallback { client.parseContact(data: Data("same".utf8), completion: $0) } as DocumentContact? != nil }
        let vision: Call = { client in self.awaitCallback { client.recognize(image: image, mode: .text, completion: $0) } as [DocumentRecognition]? != nil }
        let lift: Call = { client in self.awaitCallback { client.liftSubject(image: image, point: nil, completion: $0) } as DocumentLiftedSubject? != nil }
        let empty = Answer.unchecked(Data()), noise = FakeDocumentHelper.bulk(Data(repeating: 0xA5, count: 4096)), bare = Answer.unchecked(Data(repeating: 0xA5, count: 64))
        let cases: [(String, Call, [Answer])] = [
            ("natural", natural, [empty, noise, bare, carrying(page), FakeDocumentHelper.bulk(truncated(page)), FakeDocumentHelper.bulk((page ?? Data()) + Data([0])), FakeDocumentHelper.bulk(FakeDocumentHelper.naturalPage(count: 0)), FakeDocumentHelper.picture()]),
            ("received", received, [empty, noise, bare, .uncheckedMessage(DocumentReply.picture(Data(), surface: extra)), .uncheckedMessage(DocumentReply.picture(Data(repeating: 0xA5, count: 128), surface: extra)),
                                    try forged(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8)), extra)]),
            ("text", rich, [empty, noise, bare, carrying(text), FakeDocumentHelper.bulk(truncated(text)), FakeDocumentHelper.bulk((text ?? Data()) + Data([0])), FakeDocumentHelper.picture()]),
            ("contact", card, [empty, noise, bare, carrying(contact), FakeDocumentHelper.bulk(truncated(contact)), FakeDocumentHelper.bulk(Data(count: DocumentContactLimits.maximumReplyBytes + 1))]),
            ("vision", vision, [empty, noise, bare, FakeDocumentHelper.picture(), FakeDocumentHelper.bulk(Data([255]))]),
            ("lift", lift, [noise, bare, FakeDocumentHelper.picture(), .uncheckedMessage(DocumentReply.picture(try XCTUnwrap(DocumentWire.encode(DocumentSubject(width: 9, height: 8, rect: CGRect(x: 0, y: 0, width: 1, height: 1)))), surface: extra)),
                            .uncheckedMessage(DocumentReply.picture(try XCTUnwrap(DocumentWire.encode(DocumentSubject(width: 8, height: 8, rect: CGRect(x: 0.5, y: 0, width: 1, height: 1)))), surface: extra))]),
        ]
        for (name, call, answers) in cases {
            for (index, answer) in answers.enumerated() {
                let helper = FakeDocumentHelper.always(answer), client = helper.client()
                XCTAssertFalse(call(client), "\(name) \(index)")
                helper.answer(nil)
                XCTAssertFalse(call(client), "\(name) \(index)")
                XCTAssertEqual(helper.calls, 1, "\(name) \(index)")
                XCTAssertNotNil(awaitCallback { client.renderPDFNatural(data: Data("healthy".utf8), completion: $0) } as DocumentPDFPage?, "\(name) \(index)")
                XCTAssertEqual(client.requests.usage.bytes, 0)
            }
        }
    }

    func testBrokenFramesLoseOnlyTheHelperAndPoisonNothing() {
        for bytes in [Data(count: 64), Data([0, 0, 0, 1, 5]), Data(repeating: 0xFF, count: 512)] {
            let helper = FakeDocumentHelper.first(.bytes(bytes)), client = helper.client()
            XCTAssertNil(richText(client, "same"))
            XCTAssertNotNil(richText(client, "same"))
            XCTAssertEqual(helper.launches, 2)
        }
    }

    func testTheRealHelperAnswersAndRefusesWithoutLosingItsConnection() throws {
        let client = DocumentClient { [service = DocumentService.headless()] in service }
        XCTAssertTrue(awaitCallback(timeout: 20) { client.prewarm(completion: $0) })
        XCTAssertEqual(awaitCallback(timeout: 10) { client.importSanitizedText(data: Data("{\\rtf1\\ansi hello}".utf8), format: .rtf, completion: $0) }?.text, "hello")
        XCTAssertNil(awaitCallback(timeout: 10) { client.importSanitizedText(data: Data([255, 0, 255]), format: .rtf, completion: $0) } as DocumentAttributedText?)
        XCTAssertNil(awaitCallback(timeout: 10) { client.renderReceivedPDFPreview(data: Data("%PDF-broken".utf8), completion: $0) } as DocumentPDFPage?)
        let pdf = try makeTestPDF(width: 40, height: 30, pages: 2) { context, _ in context.fill(CGRect(x: 4, y: 4, width: 10, height: 10)) }
        let page = try XCTUnwrap(awaitCallback(timeout: 10) { client.renderPDFNatural(data: pdf, page: 1, completion: $0) } as DocumentPDFPage?)
        XCTAssertEqual(page.pageCount, 2)
        XCTAssertNil(awaitCallback(timeout: 10) { client.renderPDFNatural(data: pdf, page: 2, completion: $0) } as DocumentPDFPage?)
        let received = try XCTUnwrap(awaitCallback(timeout: 10) { client.renderReceivedPDFPreview(data: pdf, completion: $0) } as DocumentPDFPage?)
        let native = try XCTUnwrap(NSImage(data: pdf)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual([received.image.width, received.image.height], [native.width, native.height])
        XCTAssertEqual(try normalizeRGBA(received.image), try normalizeRGBA(native))
        let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nEND:VCARD\r\n"
        XCTAssertEqual(awaitCallback(timeout: 10) { client.parseContact(vCard: card, completion: $0) }?.givenName, "Alice")
        XCTAssertNotNil(awaitCallback(timeout: 20) { client.recognize(image: try! makeTestImage(width: 64, height: 64), mode: .qr, completion: $0) } as [DocumentRecognition]?)
    }
}
