import XCTest
import AppKit
import IOSurface
import DocumentMessages
@testable import DocumentXPC
@testable import DocumentServer

private final class ReceivedPDFTransportService: FakeDocumentService {
    var response: Data?
    private(set) var calls = 0

    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); calls += 1; reply(response)
    }
}

final class DocumentReceivedPDFTransportTests: XCTestCase {
    private func displayMismatchFrame() throws -> Data {
        let metadata = try XCTUnwrap(DocumentPDFWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))))
        var frame = Data([68, 79, 67, 82, 65, 83, 84, 1])
        for field in [UInt32(metadata.count), UInt32(8), UInt32(32), CGImageAlphaInfo.premultipliedLast.rawValue, UInt32.max] {
            frame.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: field >> (8 * $0)) })
        }
        frame.append(Data(repeating: 0xff, count: 32)); frame.append(metadata); frame.append(Data([0, 0, 0, 0]))
        return frame
    }

    private func healthyFrame() throws -> Data {
        try XCTUnwrap(DocumentNaturalWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1))) { _ in true })
    }

    func testLargePreviewReplyLimitsAndMalformedDisplayProfilePoisoning() throws {
        let probe = try XCTUnwrap(NSImage(data: try makeTestPDF(width: 10, height: 10))?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = max(1, probe.width / 10)
        let pageSize = CGSize(width: 6000 / scale, height: 5000 / scale)
        let data = try makeTestPDF(width: pageSize.width, height: pageSize.height) { $0.setFillColor(CGColor(srgbRed: 0.7, green: 0.3, blue: 0.1, alpha: 1)); $0.fill(CGRect(origin: .zero, size: pageSize)) }
        let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let largeSvc = ReceivedPDFTransportService()
        largeSvc.response = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewReply(data: data))
        XCTAssertGreaterThan(try XCTUnwrap(largeSvc.response).count, DocumentLimits.maximumReplyBytes)
        let largeClient = try makeTestClient(service: largeSvc)
        for _ in 0 ..< 2 {
            let result: DocumentPDFPage? = awaitCallback(timeout: 5) { done in largeClient.renderReceivedPDFPreview(data: data) { XCTAssertFalse(Thread.isMainThread); done($0) } }
            XCTAssertEqual([result?.image.width, result?.image.height], [expected.width, expected.height])
            XCTAssertEqual(result?.imageSize, pageSize)
            XCTAssertEqual(largeClient.admittedRequestCount, 0)
        }
        XCTAssertEqual(largeSvc.calls, 2)

        let capSvc = ReceivedPDFTransportService(); capSvc.response = Data(count: DocumentLimits.maximumReplyBytes + 1)
        let capClient = try makeTestClient(service: capSvc)
        var validations = 0
        for _ in 0 ..< 2 {
            XCTAssertNil(awaitCallback(timeout: 5) { capClient.parseNative(data: Data([1]), kind: DocumentNativeKind.contact.rawValue, validate: { _ in validations += 1; return true }, completion: $0) })
        }
        XCTAssertEqual([capSvc.calls, validations], [1, 0])

        let malSvc = ReceivedPDFTransportService(); malSvc.response = Data(count: DocumentLimits.maximumReplyBytes + 1)
        let malClient = try makeTestClient(service: malSvc)
        for _ in 0 ..< 2 { XCTAssertNil(awaitCallback(timeout: 5) { malClient.renderReceivedPDFPreview(data: Data("%PDF-malformed preview".utf8), completion: $0) }) }
        XCTAssertEqual(malSvc.calls, 1)
        malSvc.response = try healthyFrame()
        XCTAssertNotNil(awaitCallback(timeout: 5) { malClient.renderReceivedPDFPreview(data: Data("%PDF-healthy preview".utf8), completion: $0) })
        XCTAssertEqual(malSvc.calls, 2)

        let mismatch = try displayMismatchFrame()
        let changeSvc = ReceivedPDFTransportService(); changeSvc.response = mismatch
        let changeClient = try makeTestClient(service: changeSvc)
        let same = Data("%PDF-healthy but display changed".utf8)
        XCTAssertNil(awaitCallback(timeout: 3) { changeClient.renderReceivedPDFPreview(data: same, completion: $0) })
        changeSvc.response = try healthyFrame()
        XCTAssertNotNil(awaitCallback(timeout: 3) { changeClient.renderReceivedPDFPreview(data: same, completion: $0) })
        XCTAssertEqual(changeSvc.calls, 2)

        var invalidFormat = mismatch
        invalidFormat.replaceSubrange(16 ..< 20, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: UInt32(128) >> (8 * $0)) })
        var invalidMetadata = mismatch
        invalidMetadata[60] ^= 0xff
        for (index, malformed) in [Data(mismatch.dropLast()), mismatch + Data([0]), invalidFormat, invalidMetadata].enumerated() {
            let svc = ReceivedPDFTransportService(); svc.response = malformed
            let c = try makeTestClient(service: svc)
            for _ in 0 ..< 2 {
                XCTAssertNil(awaitCallback(timeout: 3) { c.renderReceivedPDFPreview(data: Data("%PDF-malformed display frame \(index)".utf8), completion: $0) })
                svc.response = try healthyFrame()
            }
            XCTAssertEqual(svc.calls, 1)
        }
    }
}
