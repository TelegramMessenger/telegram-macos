import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class ReceivedPDFTransportService: NSObject, DocumentServiceXPC {
    var response: Data?
    private(set) var calls = 0

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        calls += 1
        reply(response)
    }

    final class Connection: NSXPCConnection {
        let service: ReceivedPDFTransportService
        init(_ service: ReceivedPDFTransportService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
}

final class DocumentReceivedPDFTransportTests: XCTestCase {
    private func client(_ service: ReceivedPDFTransportService) throws -> DocumentClient {
        let client = DocumentClient { ReceivedPDFTransportService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        return client
    }

    private func pdf(width: CGFloat = 6000, height: CGFloat = 5000) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0.7, green: 0.3, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    func testLargeReceivedPreviewCrossesNativeReplyLimitWithoutBecomingPoison() throws {
        let probe = try XCTUnwrap(NSImage(data: try pdf(width: 10, height: 10))?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = max(1, probe.width / 10)
        let pageSize = CGSize(width: 6000 / scale, height: 5000 / scale)
        let data = try pdf(width: pageSize.width, height: pageSize.height)
        let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(expected.width, Int(pageSize.width) * scale)
        XCTAssertEqual(expected.height, Int(pageSize.height) * scale)
        let service = ReceivedPDFTransportService()
        service.response = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewReply(data: data))
        XCTAssertGreaterThan(try XCTUnwrap(service.response).count, DocumentLimits.maximumReplyBytes)
        let client = try client(service)
        for _ in 0 ..< 2 {
            let done = expectation(description: "large preview delivered")
            client.renderReceivedPDFPreview(data: data) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result?.image.width, expected.width)
                XCTAssertEqual(result?.image.height, expected.height)
                XCTAssertEqual(result?.imageSize, pageSize)
                XCTAssertEqual(client.admittedRequestCount, 0)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(service.calls, 2)
    }

    func testOtherNativeRepliesRetainTheirSmallerLimitAndTerminalRejection() throws {
        let service = ReceivedPDFTransportService()
        service.response = Data(count: DocumentLimits.maximumReplyBytes + 1)
        let client = try client(service)
        var validations = 0
        for _ in 0 ..< 2 {
            let done = expectation(description: "oversized native reply rejected")
            client.parseNative(data: Data([1]), kind: DocumentNativeKind.contact.rawValue, validate: { _ in
                validations += 1
                return true
            }) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(validations, 0)
    }

    func testMalformedReceivedPreviewIsTerminalAndHealthyPDFRecovers() throws {
        let service = ReceivedPDFTransportService()
        service.response = Data(count: DocumentLimits.maximumReplyBytes + 1)
        let client = try client(service)
        let malformed = Data("%PDF-malformed preview".utf8)
        for _ in 0 ..< 2 {
            let done = expectation(description: "malformed received preview rejected")
            client.renderReceivedPDFPreview(data: malformed) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(service.calls, 1)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))
        service.response = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, pixels: Data([0, 0, 0, 0])))
        let done = expectation(description: "healthy preview recovers")
        client.renderReceivedPDFPreview(data: Data("%PDF-healthy preview".utf8)) { result in
            XCTAssertNotNil(result)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(service.calls, 2)
    }
    func testDisplayProfileChangeReturnsPlaceholderWithoutPoisoningTheReceivedPDF() throws {
        let metadata = try XCTUnwrap(DocumentPDFWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))))
        var mismatch = Data([68, 79, 67, 82, 65, 83, 84, 1])
        for field in [UInt32(metadata.count), UInt32(8), UInt32(32), CGImageAlphaInfo.premultipliedLast.rawValue, UInt32.max] {
            var field = field.littleEndian
            withUnsafeBytes(of: &field) { mismatch.append(contentsOf: $0) }
        }
        mismatch.append(Data(repeating: 0xff, count: 32))
        mismatch.append(metadata)
        mismatch.append(Data([0, 0, 0, 0]))
        let service = ReceivedPDFTransportService()
        service.response = mismatch
        let client = try client(service)
        let data = Data("%PDF-healthy but display changed".utf8)
        let placeholder = expectation(description: "display mismatch returns placeholder")
        client.renderReceivedPDFPreview(data: data) { result in
            XCTAssertNil(result)
            placeholder.fulfill()
        }
        wait(for: [placeholder], timeout: 3)
        service.response = try XCTUnwrap(DocumentNaturalWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1)), pixels: Data([0, 0, 0, 0])))
        let recovered = expectation(description: "same PDF recovers after profile change")
        client.renderReceivedPDFPreview(data: data) { result in
            XCTAssertNotNil(result)
            recovered.fulfill()
        }
        wait(for: [recovered], timeout: 3)
        XCTAssertEqual(service.calls, 2)
    }

    func testMalformedDisplayProfileFramesRemainTerminal() throws {
        let metadata = try XCTUnwrap(DocumentPDFWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))))
        var reply = Data([68, 79, 67, 82, 65, 83, 84, 1])
        for field in [UInt32(metadata.count), UInt32(8), UInt32(32), CGImageAlphaInfo.premultipliedLast.rawValue, UInt32.max] {
            var field = field.littleEndian
            withUnsafeBytes(of: &field) { reply.append(contentsOf: $0) }
        }
        reply.append(Data(repeating: 0xff, count: 32))
        reply.append(metadata)
        reply.append(Data([0, 0, 0, 0]))
        var invalidFormat = reply
        invalidFormat.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(128).littleEndian, toByteOffset: 16, as: UInt32.self) }
        var invalidMetadata = reply
        invalidMetadata[60] ^= 0xff
        let variants = [Data(reply.dropLast()), reply + Data([0]), invalidFormat, invalidMetadata]
        for (index, malformed) in variants.enumerated() {
            let service = ReceivedPDFTransportService()
            service.response = malformed
            let client = try client(service)
            for attempt in 0 ..< 2 {
                let denied = expectation(description: "malformed display frame stays terminal \(index) \(attempt)")
                client.renderReceivedPDFPreview(data: Data("%PDF-malformed display frame \(index)".utf8)) { result in
                    XCTAssertNil(result)
                    denied.fulfill()
                }
                wait(for: [denied], timeout: 3)
                service.response = try XCTUnwrap(DocumentNaturalWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1)), pixels: Data([0, 0, 0, 0])))
            }
            XCTAssertEqual(service.calls, 1)
        }
    }

}
