import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class IndependentRecognitionService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: IndependentRecognitionService
        init(_ service: IndependentRecognitionService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    weak var connection: NSXPCConnection?
    var board: IOSurface?
    var recognitionStarted: (() -> Void)?
    var recognitionReply: ((Data?) -> Void)?
    var cancelled: (() -> Void)?
    var pending = true
    var pendingPDF = false
    var pdfReply: ((Data?) -> Void)?
    var culprit = false
    var calls = 0

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) { self.board = board }
    func cancel(_ request: Int64) { cancelled?() }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        calls += 1
        if pendingPDF { pdfReply = reply; return }
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))
        reply(DocumentNaturalWire.encode(metadata: metadata, pixels: Data([0, 0, 0, 0])))
    }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        beginRecognition(reply: reply)
    }
    func beginRecognition(reply: @escaping (Data?) -> Void) {
        calls += 1
        recognitionReply = reply
        recognitionStarted?()
        if !pending { reply(DocumentWire.encode([DocumentRecognition]())) }
    }
}

final class DocumentIndependentRecognitionTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    private func client(pdf: IndependentRecognitionService, recognition: IndependentRecognitionService, file: URL? = nil) -> DocumentClient {
        let client = DocumentClient(poisonFile: file, recognitionConnection: { IndependentRecognitionService.Connection(recognition) }) { IndependentRecognitionService.Connection(pdf) }
        #if DEBUG
        client.requiresBoard = false
        client.testCulpritMarker = { recognition.culprit || pdf.culprit }
        client.testRecognizeWithoutSurface = { _, reply in recognition.beginRecognition(reply: reply) }
        #endif
        client.backoff = 0.001
        return client
    }

    func testReceivedPDFCompletesWhileAutomaticRecognitionRemainsPending() throws {
        let pdf = IndependentRecognitionService(), recognition = IndependentRecognitionService()
        let client = client(pdf: pdf, recognition: recognition)
        let started = expectation(description: "recognition pending")
        recognition.recognitionStarted = { started.fulfill() }
        let cancelledCallback = expectation(description: "cancelled recognition callback")
        cancelledCallback.isInverted = true
        let token = client.recognize(image: try image(), mode: .textAndQR) { _ in cancelledCallback.fulfill() }
        wait(for: [started], timeout: 2)
        let completed = expectation(description: "PDF completes independently")
        client.renderReceivedPDFPreview(data: Data("%PDF-thumbnail".utf8)) { page in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertNotNil(page)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        XCTAssertEqual(pdf.calls, 1)
        XCTAssertEqual(recognition.calls, 1)
        let cancel = expectation(description: "cancellation reaches recognition lane")
        recognition.cancelled = { cancel.fulfill() }
        token.cancel()
        wait(for: [cancel], timeout: 1)
        recognition.recognitionReply?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [cancelledCallback], timeout: 0.03)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testRecognitionLossDoesNotInvalidatePDFAndRecognitionRecovers() throws {
        let pdf = IndependentRecognitionService(), recognition = IndependentRecognitionService()
        let client = client(pdf: pdf, recognition: recognition)
        let started = expectation(description: "recognition started")
        recognition.recognitionStarted = { started.fulfill() }
        let placeholder = expectation(description: "lost recognition placeholder")
        client.recognize(image: try image(), mode: .qr) { value in XCTAssertNil(value); placeholder.fulfill() }
        wait(for: [started], timeout: 2)
        recognition.connection?.invalidate()
        wait(for: [placeholder], timeout: 2)
        let healthy = expectation(description: "independent PDF and fresh recognition")
        healthy.expectedFulfillmentCount = 2
        recognition.recognitionStarted = nil
        recognition.pending = false
        client.recognize(image: try image(), mode: .text) { value in XCTAssertNotNil(value); healthy.fulfill() }
        client.renderReceivedPDFPreview(data: Data("%PDF-healthy".utf8)) { value in XCTAssertNotNil(value); healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testSharedClientAndLabConfigureSeparateSandboxedRecognitionService() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift"))
        let shared = try XCTUnwrap(source.range(of: "public static let shared"))
        let operation = try XCTUnwrap(source.range(of: "private enum Operation"))
        let route = String(source[shared.lowerBound ..< operation.lowerBound])
        XCTAssertTrue(route.contains("recognitionConnection:"))
        XCTAssertTrue(route.contains("DocumentFastService.xpc"))
        let lab = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertTrue(lab.contains("recognitionConnection:"))
    }

    func testIndependentLanesShareTheExistingAdmissionBudget() throws {
        let pdf = IndependentRecognitionService(), recognition = IndependentRecognitionService()
        pdf.pendingPDF = true
        let client = client(pdf: pdf, recognition: recognition)
        let input = try image()
        let started = expectation(description: "recognition active")
        recognition.recognitionStarted = { started.fulfill() }
        var tokens = [client.recognize(image: input, mode: .textAndQR) { _ in }]
        wait(for: [started], timeout: 2)
        recognition.recognitionStarted = nil
        for index in 0 ..< 12 {
            tokens.append(client.recognize(image: input, mode: .qr) { _ in })
            tokens.append(client.renderReceivedPDFPreview(data: Data("%PDF-\(index)".utf8)) { _ in })
        }
        XCTAssertLessThanOrEqual(client.admittedRequestCount, DocumentLimits.maximumQueued)
        tokens.forEach { $0.cancel() }
        recognition.recognitionReply?(nil)
        pdf.pdfReply?(nil)
        recognition.pending = false
        pdf.pendingPDF = false
        let drained = expectation(description: "cancelled admissions released")
        client.recognize(image: input, mode: .text) { _ in drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    func testRecognitionCulpritRemainsTerminalAcrossLaneRecreation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("recognition-lane-\(UUID().uuidString)/poison")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let pdf = IndependentRecognitionService(), recognition = IndependentRecognitionService()
        let first = client(pdf: pdf, recognition: recognition, file: file)
        let input = try image()
        let started = expectation(description: "culprit recognition active")
        recognition.recognitionStarted = { started.fulfill() }
        let placeholder = expectation(description: "culprit placeholder")
        first.recognize(image: input, mode: .text) { value in XCTAssertNil(value); placeholder.fulfill() }
        wait(for: [started], timeout: 2)
        recognition.culprit = true
        recognition.connection?.invalidate()
        wait(for: [placeholder], timeout: 2)
        recognition.recognitionStarted = nil
        recognition.culprit = false
        recognition.pending = false
        let next = client(pdf: pdf, recognition: recognition, file: file)
        let rejected = expectation(description: "original pixels remain terminal")
        next.recognize(image: input, mode: .qr) { value in XCTAssertNil(value); rejected.fulfill() }
        wait(for: [rejected], timeout: 2)
        XCTAssertEqual(recognition.calls, 1)
        let recovered = expectation(description: "PDF independent of recognition culprit")
        next.renderReceivedPDFPreview(data: Data("%PDF-independent-healthy".utf8)) { value in XCTAssertNotNil(value); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
    }
}
