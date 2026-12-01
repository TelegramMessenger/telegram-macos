import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentLargeAttachmentTests: XCTestCase {
    func testLargeAttachmentAllowanceDoesNotExpandContactParsing() {
        var data = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice\r\nEND:VCARD\r\n".utf8)
        data.append(Data(repeating: 10, count: 8 * 1024 * 1024))
        XCTAssertNil(DocumentNativeParser.parseContact(data))
    }

    func testTenMiBPDFAttachmentPreservesUploadAndCaption() throws {
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let consumer = try XCTUnwrap(CGDataConsumer(data: pdf))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        var bytes = pdf as Data
        bytes.append(Data(repeating: 32, count: 10 * 1024 * 1024 - bytes.count))
        let attachment = NSTextAttachment()
        attachment.fileWrapper = FileWrapper(regularFileWithContents: bytes)
        attachment.fileWrapper?.preferredFilename = "scan.pdf"
        let source = NSMutableAttributedString(string: "caption ")
        source.append(NSAttributedString(attachment: attachment))
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        let baseline = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
        XCTAssertGreaterThan(data.count, 8 * 1024 * 1024)
        for format in [DocumentTextFormat.rtfd, .rtf] {
            let parsed = try XCTUnwrap(DocumentParser.importText(data: data, format: format))
            let wire = try XCTUnwrap(DocumentWire.encode(parsed))
            let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: wire))
            let restored = try XCTUnwrap(decoded.makeAttributedString())
            XCTAssertEqual(restored.string, baseline.string)
            let restoredAttachment = try XCTUnwrap(restored.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)
            let baselineAttachment = try XCTUnwrap(baseline.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)
            XCTAssertEqual(restoredAttachment.fileWrapper?.regularFileContents, baselineAttachment.fileWrapper?.regularFileContents)
            XCTAssertEqual(restoredAttachment.fileWrapper?.filename, "scan.pdf")
            XCTAssertNil(restoredAttachment.attachmentCell)
        }
    }

    func testLargeRTFDReachesTransportAdmission() {
        let connected = expectation(description: "large rich payload admitted")
        let completed = expectation(description: "failed connection completes")
        let client = DocumentClient { connected.fulfill(); return nil }
        client.requiresBoard = false
        client.importText(data: Data(repeating: 32, count: 10 * 1024 * 1024), format: .rtfd) {
            XCTAssertNil($0)
            completed.fulfill()
        }
        wait(for: [connected, completed], timeout: 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }
}
