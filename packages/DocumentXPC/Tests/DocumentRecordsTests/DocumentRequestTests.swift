import DocumentRecords
import XCTest

final class DocumentRequestTests: XCTestCase {
    func testWarmupAndPDFRequestsStayOnTheirLanes() {
        let subject = DocumentRequestKind.warmUp(.subject)
        XCTAssertEqual(subject.operation, .warmUpSubject)
        XCTAssertTrue(subject.accepts(bytes: 0))
        XCTAssertEqual(DocumentRequestKind.warmUp([.pdf, .text]).operation, .warmUp)
        XCTAssertFalse(DocumentRequestKind.warmUp([.subject, .pdf]).accepts(bytes: 0))
        XCTAssertTrue(DocumentRequestKind.naturalPDF(page: Int(Int32.max), includeText: true).accepts(bytes: 1))
        XCTAssertFalse(DocumentRequestKind.naturalPDF(page: -1, includeText: false).accepts(bytes: 1))
        XCTAssertFalse(DocumentRequestKind.receivedPDF.accepts(bytes: 1, image: (1, 1)))
    }

    func testImageAndPayloadAreCheckedTogether() {
        let passport = DocumentRequestKind.native(.passport), contact = DocumentRequestKind.native(.contact)
        XCTAssertTrue(passport.accepts(bytes: 1, image: (8192, 1)))
        XCTAssertFalse(passport.accepts(bytes: 1))
        XCTAssertFalse(passport.accepts(bytes: 0, image: (4, 4)))
        XCTAssertFalse(passport.accepts(bytes: DocumentLimits.maximumInputBytes + 1, image: (4, 4)))
        XCTAssertFalse(passport.accepts(bytes: 1, image: (.max, 4)))
        XCTAssertTrue(contact.accepts(bytes: DocumentLimits.maximumContactBytes))
        XCTAssertFalse(contact.accepts(bytes: DocumentLimits.maximumContactBytes + 1))
        XCTAssertFalse(contact.accepts(bytes: 1, image: (4, 4)))
        let scan = DocumentRequestKind.recognize(.text, reportsProgress: true)
        XCTAssertTrue(scan.accepts(bytes: 0, image: (4, 4)))
        XCTAssertFalse(scan.accepts(bytes: 1, image: (4, 4)))
    }

    func testSubjectAndTextLimits() {
        let lift = DocumentRequestKind.liftSubject(CGPoint(x: 0, y: 1))
        XCTAssertTrue(lift.accepts(bytes: DocumentLimits.maximumColorSpaceBytes, image: (4096, 4096)))
        XCTAssertFalse(lift.accepts(bytes: 1, image: (4096, 4097)))
        XCTAssertFalse(DocumentRequestKind.liftSubject(CGPoint(x: CGFloat.nan, y: 0)).accepts(bytes: 1, image: (1, 1)))
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "{host}")
        XCTAssertTrue(DocumentRequestKind.text(.inlineMarkdown, labels).accepts(bytes: DocumentTextPolicy.maximumInputBytes))
        XCTAssertFalse(DocumentRequestKind.text(.outgoingMarkdown, labels).accepts(bytes: 1))
    }
}
