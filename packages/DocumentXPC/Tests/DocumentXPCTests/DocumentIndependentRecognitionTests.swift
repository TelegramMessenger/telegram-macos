import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class IndependentRecognitionService: FakeDocumentService {
    var recognitionStarted: (() -> Void)?
    var recognitionReply: ((Data?) -> Void)?
    var cancelled: (() -> Void)?
    var pending = true, pendingPDF = false
    var pdfReply: ((Data?) -> Void)?
    var calls = 0

    override func cancel(_ request: Int64) { cancelled?() }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        calls += 1
        if pendingPDF { pdfReply = reply; return }
        reply(DocumentNaturalWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))) { _ in true })
    }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { beginRecognition(reply: reply) }
    func beginRecognition(reply: @escaping (Data?) -> Void) {
        calls += 1; recognitionReply = reply; recognitionStarted?()
        if !pending { reply(DocumentWire.encode([DocumentRecognition]())) }
    }
}

final class DocumentIndependentRecognitionTests: XCTestCase {
    private func client(pdf: IndependentRecognitionService, recognition: IndependentRecognitionService, file: URL? = nil) throws -> DocumentClient {
        let client = try makeTestClient(service: pdf, poisonFile: file, recognition: recognition)
        #if DEBUG
        client.testCulpritMarker = { recognition.culprit || pdf.culprit }
        client.testRecognizeWithoutSurface = { _, reply in recognition.beginRecognition(reply: reply) }
        #endif
        client.backoff = 0.001
        return client
    }

    func testIndependentLanesOverlapRecoverShareAdmissionBudgetAndPersistCulprit() throws {
        let image = try makeTestImage(width: 4, height: 4)
        let pdf1 = IndependentRecognitionService(), rec1 = IndependentRecognitionService()
        let c1 = try client(pdf: pdf1, recognition: rec1)
        let started1 = expectation(description: "recognition pending")
        rec1.recognitionStarted = { started1.fulfill() }
        let suppressed = expectation(description: "cancelled"); suppressed.isInverted = true
        let token = c1.recognize(image: image, mode: .textAndQR) { _ in suppressed.fulfill() }
        wait(for: [started1], timeout: 2)
        let page: DocumentPDFPage? = awaitCallback(timeout: 1) { done in c1.renderReceivedPDFPreview(data: Data("%PDF-thumbnail".utf8)) { XCTAssertFalse(Thread.isMainThread); done($0) } }
        XCTAssertNotNil(page); XCTAssertEqual([pdf1.calls, rec1.calls], [1, 1])
        let cancel = expectation(description: "cancel reaches lane")
        rec1.cancelled = { cancel.fulfill() }
        token.cancel(); wait(for: [cancel], timeout: 1)
        rec1.recognitionReply?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [suppressed], timeout: 0.03)
        XCTAssertEqual(c1.admittedRequestCount, 0)

        let pdf2 = IndependentRecognitionService(), rec2 = IndependentRecognitionService()
        let c2 = try client(pdf: pdf2, recognition: rec2)
        let started2 = expectation(description: "started")
        rec2.recognitionStarted = { started2.fulfill() }
        let lost = expectation(description: "lost")
        c2.recognize(image: image, mode: .qr) { XCTAssertNil($0); lost.fulfill() }
        wait(for: [started2], timeout: 2)
        rec2.connection?.invalidate(); wait(for: [lost], timeout: 2)
        let healthy = expectation(description: "recovered"); healthy.expectedFulfillmentCount = 2
        rec2.recognitionStarted = nil; rec2.pending = false
        c2.recognize(image: image, mode: .text) { XCTAssertNotNil($0); healthy.fulfill() }
        c2.renderReceivedPDFPreview(data: Data("%PDF-healthy".utf8)) { XCTAssertNotNil($0); healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(c2.admittedRequestCount, 0)

        let pdf3 = IndependentRecognitionService(), rec3 = IndependentRecognitionService()
        pdf3.pendingPDF = true
        let c3 = try client(pdf: pdf3, recognition: rec3)
        let started3 = expectation(description: "active")
        rec3.recognitionStarted = { started3.fulfill() }
        var tokens = [c3.recognize(image: image, mode: .textAndQR) { _ in }]
        wait(for: [started3], timeout: 2)
        rec3.recognitionStarted = nil
        for index in 0 ..< 12 {
            tokens.append(c3.recognize(image: image, mode: .qr) { _ in })
            tokens.append(c3.renderReceivedPDFPreview(data: Data("%PDF-\(index)".utf8)) { _ in })
        }
        XCTAssertLessThanOrEqual(c3.admittedRequestCount, DocumentLimits.maximumQueued)
        tokens.forEach { $0.cancel() }
        rec3.recognitionReply?(nil); pdf3.pdfReply?(nil); rec3.pending = false; pdf3.pendingPDF = false
        let _: [DocumentRecognition]? = awaitCallback { c3.recognize(image: image, mode: .text, completion: $0) }

        let file = try makeTempPoisonFile(prefix: "recognition-lane")
        let pdf4 = IndependentRecognitionService(), rec4 = IndependentRecognitionService()
        let first = try client(pdf: pdf4, recognition: rec4, file: file)
        let started4 = expectation(description: "culprit active")
        rec4.recognitionStarted = { started4.fulfill() }
        let placeholder = expectation(description: "culprit placeholder")
        first.recognize(image: image, mode: .text) { XCTAssertNil($0); placeholder.fulfill() }
        wait(for: [started4], timeout: 2)
        rec4.markCulpritAndInvalidate(); wait(for: [placeholder], timeout: 2)
        rec4.recognitionStarted = nil; rec4.culprit = false; rec4.pending = false
        let next = try client(pdf: pdf4, recognition: rec4, file: file)
        XCTAssertNil(awaitCallback { next.recognize(image: image, mode: .qr, completion: $0) })
        XCTAssertEqual(rec4.calls, 1)
        XCTAssertNotNil(awaitCallback { next.renderReceivedPDFPreview(data: Data("%PDF-independent-healthy".utf8), completion: $0) })
    }
}
