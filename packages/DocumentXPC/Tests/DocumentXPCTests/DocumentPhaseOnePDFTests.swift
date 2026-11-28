import XCTest
import AppKit
import PDFKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class PhaseOnePDFService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: PhaseOnePDFService
        init(_ service: PhaseOnePDFService) { self.service = service; super.init(); service.connection = self; service.culprit = false }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
    weak var connection: NSXPCConnection?
    var calls = 0
    var culprit = false
    var crash = true
    var reply: Data?
    var received = false
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { complete(reply) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { complete { reply($0, nil) } }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { received = kind == 7; complete(reply) }
    private func complete(_ completion: @escaping (Data?) -> Void) {
        calls += 1
        if crash { crash = false; culprit = true; connection?.invalidate() }
        else { completion(reply) }
    }
}

final class DocumentPhaseOnePDFTests: XCTestCase {
    private let receivedKind: Int32 = 7

    private func fixture() throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 403, height: 601)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for page in 0 ..< 2 {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(srgbRed: 0.71, green: 0.34, blue: 0.17, alpha: 0.67))
            context.fill(CGRect(x: 10 + page * 40, y: 20, width: 110, height: 170))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 0.4))
            context.fillEllipse(in: CGRect(x: 70, y: 100, width: 170, height: 230))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }

    private func received(_ client: DocumentClient, data: Data, completion: @escaping (DocumentPDFPage?) -> Void) {
        client.renderReceivedPDFPreview(data: data, completion: completion)
    }

    func testReceivedPreviewMatchesUnchangedImageImportPixelsAndLogicalSize() throws {
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: fixture()))
            let page = try XCTUnwrap(document.page(at: 0))
            page.rotation = rotation
            page.setBounds(CGRect(x: 25, y: 35, width: 303.4, height: 401.6), for: .cropBox)
            let data = try XCTUnwrap(document.dataRepresentation())
            let original = try XCTUnwrap(NSImage(data: data))
            let expected = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let reply = try XCTUnwrap(DocumentNativeParser.parse(data: data, kind: receivedKind, surface: nil))
            let actual = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            XCTAssertEqual(actual.imageSize, original.size)
            XCTAssertEqual(actual.image.width, expected.width)
            XCTAssertEqual(actual.image.height, expected.height)
            XCTAssertTrue(actual.text.isEmpty)
            XCTAssertEqual(try pixels(actual.image), try pixels(expected), "rotation \(rotation)")
        }
    }

    func testReceivedPreviewAcceptsOnlyPDF() throws {
        XCTAssertNotNil(DocumentNativeKind(rawValue: receivedKind))
        XCTAssertNil(DocumentNativeParser.parse(data: Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"8\"/>".utf8), kind: receivedKind, surface: nil))
        XCTAssertNil(DocumentNativeParser.parse(data: Data("not a document".utf8), kind: receivedKind, surface: nil))
        XCTAssertNil(DocumentNativeParser.parse(data: Data(), kind: receivedKind, surface: nil))
    }

    func testReceivedPreviewDoesNotOpenASecondGeometryOrTextParser() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DocumentServer/DocumentParser.swift")
        let text = try String(contentsOf: source)
        let start = try XCTUnwrap(text.range(of: "public static func renderReceivedPDFPreviewReply"))
        let end = try XCTUnwrap(text.range(of: "public static func renderNaturalReply", range: start.upperBound ..< text.endIndex))
        let route = String(text[start.lowerBound ..< end.lowerBound])
        XCTAssertTrue(route.contains("NSImage(data: data)"))
        XCTAssertTrue(route.contains("cgImage(forProposedRect: nil, context: nil, hints: nil)"))
        XCTAssertFalse(route.contains("CGPDFDocument("))
        XCTAssertFalse(route.contains("PDFDocument("))
        XCTAssertFalse(route.contains(".string"))
    }

    func testReceivedPreviewCrashIsTerminalAcrossPDFConsumersAndRestartWhileHealthyPayloadRecovers() throws {
        #if DEBUG
        for receivedFirst in [false, true] {
            for restart in [false, true] {
                let service = PhaseOnePDFService()
                service.reply = DocumentParser.renderNaturalReply(data: try fixture(), page: 0, includeText: false)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("phase-one-pdf-\(UUID().uuidString)/poison")
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                func client() -> DocumentClient {
                    let client = DocumentClient(poisonFile: file) { PhaseOnePDFService.Connection(service) }
                    client.requiresBoard = false
                    client.testCulpritMarker = { service.culprit }
                    client.backoff = 0.001
                    return client
                }
                func submit(_ client: DocumentClient, received: Bool, data: Data, completion: @escaping (DocumentPDFPage?) -> Void) {
                    if received { self.received(client, data: data, completion: completion) }
                    else { client.renderPDFNatural(data: data, includeText: false, completion: completion) }
                }
                let initial = client()
                let culprit = Data("%PDF-terminal received document".utf8)
                let crashed = expectation(description: "crash produces placeholder")
                submit(initial, received: receivedFirst, data: culprit) { XCTAssertNil($0); crashed.fulfill() }
                wait(for: [crashed], timeout: 3)
                XCTAssertEqual(service.calls, 1)
                let next = restart ? client() : initial
                let denied = expectation(description: "culprit is terminal across consumers")
                submit(next, received: !receivedFirst, data: culprit) { XCTAssertNil($0); denied.fulfill() }
                wait(for: [denied], timeout: 3)
                XCTAssertEqual(service.calls, 1)
                let recovered = expectation(description: "unrelated PDF recovers asynchronously")
                received(next, data: try fixture()) { page in
                    XCTAssertFalse(Thread.isMainThread)
                    XCTAssertNotNil(page)
                    recovered.fulfill()
                }
                wait(for: [recovered], timeout: 3)
                XCTAssertEqual(service.calls, 2)
                XCTAssertTrue(service.received)
            }
        }
        #else
        throw XCTSkip("Debug fault injection required")
        #endif
    }
}
