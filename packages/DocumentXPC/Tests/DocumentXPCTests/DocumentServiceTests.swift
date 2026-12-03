import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentServiceTests: XCTestCase {
    func testImmediateNextRequestCannotRaceAdmissionRelease() throws {
        #if DEBUG
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let done = expectation(description: "chained parser requests")
        let input = Data("{\\rtf1\\ansi hello}".utf8)
        session.importText(input, request: 1, format: DocumentTextFormat.rtf.rawValue) { first in
            XCTAssertNotNil(DocumentWire.decode(DocumentAttributedText.self, data: first))
            session.importText(input, request: 2, format: DocumentTextFormat.rtf.rawValue) { second in
                XCTAssertNotNil(DocumentWire.decode(DocumentAttributedText.self, data: second))
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
        #else
        throw XCTSkip("Direct parser session test requires debug-only memory board")
        #endif
    }

    func testParserRejectionIsDistinctFromAdmissionRefusal() throws {
        #if DEBUG
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let done = expectation(description: "terminal parser rejection")
        session.importText(Data([255, 0, 255]), request: 1, format: DocumentTextFormat.rtf.rawValue) { value in
            XCTAssertEqual(value, Data())
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        #else
        throw XCTSkip("Direct parser session test requires debug-only memory board")
        #endif
    }
}
