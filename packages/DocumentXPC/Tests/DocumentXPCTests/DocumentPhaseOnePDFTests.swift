import XCTest
import AppKit
import PDFKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class PhaseOnePDFService: FakeDocumentService {
    var calls = 0, crash = true, received = false
    var reply: Data?

    override func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { complete(reply) }
    override func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { complete { reply($0, nil) } }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { received = kind == 7; complete(reply) }
    private func complete(_ completion: @escaping (Data?) -> Void) {
        calls += 1
        if crash { crash = false; markCulpritAndInvalidate() } else { completion(reply) }
    }
}

final class DocumentPhaseOnePDFTests: XCTestCase {
    private let receivedKind: Int32 = 7

    private func fixture() throws -> Data {
        try makeTestPDF(width: 403, height: 601, pages: 2) { context, page in
            context.setFillColor(CGColor(srgbRed: 0.71, green: 0.34, blue: 0.17, alpha: 0.67))
            context.fill(CGRect(x: 10 + page * 40, y: 20, width: 110, height: 170))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 0.4))
            context.fillEllipse(in: CGRect(x: 70, y: 100, width: 170, height: 230))
        }
    }

    func testReceivedPreviewMatchesNativeImportAcceptsOnlyPDFAndSharesTerminalCrashPoison() throws {
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: fixture()))
            let page = try XCTUnwrap(document.page(at: 0))
            page.rotation = rotation
            page.setBounds(CGRect(x: 25, y: 35, width: 303.4, height: 401.6), for: .cropBox)
            let data = try XCTUnwrap(document.dataRepresentation())
            let original = try XCTUnwrap(NSImage(data: data))
            let expected = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let actual = try XCTUnwrap(DocumentNaturalWire.decode(try XCTUnwrap(DocumentNativeParser.parse(data: data, kind: receivedKind, surface: nil))))
            XCTAssertEqual(actual.imageSize, original.size)
            XCTAssertEqual([actual.image.width, actual.image.height], [expected.width, expected.height])
            XCTAssertEqual(try normalizeRGBA(actual.image), try normalizeRGBA(expected), "rotation \(rotation)")
        }
        XCTAssertNotNil(DocumentNativeKind(rawValue: receivedKind))
        for invalid in [Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"8\"/>".utf8), Data("not a document".utf8), Data()] {
            XCTAssertNil(DocumentNativeParser.parse(data: invalid, kind: receivedKind, surface: nil))
        }
        #if DEBUG
        let validPDF = try fixture()
        let validReply = DocumentParser.renderNaturalReply(data: validPDF, page: 0, includeText: false)
        for receivedFirst in [false, true] {
            for restart in [false, true] {
                let service = PhaseOnePDFService(); service.reply = validReply
                let file = try makeTempPoisonFile(prefix: "phase-one-pdf")
                func makeClient() throws -> DocumentClient { let c = try makeTestClient(service: service, poisonFile: file); c.backoff = 0.001; return c }
                func submit(_ client: DocumentClient, received: Bool, data: Data) -> DocumentPDFPage? {
                    awaitCallback(timeout: 3) { done in
                        if received { client.renderReceivedPDFPreview(data: data, completion: done) }
                        else { client.renderPDFNatural(data: data, includeText: false, completion: done) }
                    }
                }
                let initial = try makeClient()
                let culprit = Data("%PDF-terminal received document".utf8)
                XCTAssertNil(submit(initial, received: receivedFirst, data: culprit))
                let next = restart ? try makeClient() : initial
                XCTAssertNil(submit(next, received: !receivedFirst, data: culprit))
                XCTAssertEqual(service.calls, 1)
                let ok: DocumentPDFPage? = awaitCallback(timeout: 3) { done in next.renderReceivedPDFPreview(data: validPDF) { XCTAssertFalse(Thread.isMainThread); done($0) } }
                XCTAssertNotNil(ok); XCTAssertEqual(service.calls, 2); XCTAssertTrue(service.received)
            }
        }
        #endif
    }
}
