import DocumentRecords
import XCTest

final class DocumentRequestTests: XCTestCase {
    func testPixelBudgetRoundsEachAllocationSeparately() throws {
        let padded = try XCTUnwrap(DocumentPixelLayout(width: 71, height: 197, bytesPerRow: 384, pageSize: 16384))
        XCTAssertEqual(padded.surfaceBytes, 81920)
        XCTAssertEqual(padded.stripRows, 64)
        XCTAssertEqual(padded.scratchBytes, 32768)
        let small = try XCTUnwrap(DocumentPixelLayout(width: 1, height: 3, bytesPerRow: 128, pageSize: 4096))
        XCTAssertEqual(small.stripRows, 3)
        XCTAssertEqual(small.surfaceBytes, 4096)
        XCTAssertEqual(small.scratchBytes, 4096)
        let narrow = try XCTUnwrap(DocumentPixelLayout(width: 1, height: 8192, bytesPerRow: 128, pageSize: 16384))
        XCTAssertEqual(narrow.surfaceBytes, 1048576)
        XCTAssertEqual(narrow.scratchBytes, 16384)
    }

    func testPixelBudgetRejectsInvalidAndOversizedLayouts() {
        for value in [Int.min, -1, 0, Int.max] {
            XCTAssertNil(DocumentPixelLayout(width: value, height: 1, bytesPerRow: 4, pageSize: 4096))
            XCTAssertNil(DocumentPixelLayout(width: 1, height: value, bytesPerRow: 4, pageSize: 4096))
            XCTAssertNil(DocumentPixelLayout(width: 1, height: 1, bytesPerRow: value, pageSize: 4096))
            XCTAssertNil(DocumentPixelLayout(width: 1, height: 1, bytesPerRow: 4, pageSize: value))
        }
        XCTAssertNil(DocumentPixelLayout(width: 71, height: 197, bytesPerRow: 283, pageSize: 4096))
        XCTAssertNil(DocumentPixelLayout(width: 8192, height: 8192, bytesPerRow: 32769, pageSize: 4096))
        XCTAssertEqual(DocumentPixelLayout(width: 8192, height: 8192, bytesPerRow: 32768, pageSize: 4096)?.surfaceBytes, DocumentLimits.maximumPixelBytes)
    }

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

    func testNativeKindsKeepTheirNumbers() {
        let kinds: [Int32: DocumentNativeKind] = [1: .contact, 4: .favicon, 5: .wallpaper, 6: .sizedImage, 8: .preparedSVG, 9: .boundedImage]
        for number in Int32(-1) ... 16 { XCTAssertEqual(DocumentNativeKind(rawValue: number), kinds[number], "\(number)") }
    }

    func testImageAndPayloadAreCheckedTogether() {
        let icon = DocumentRequestKind.native(.favicon), contact = DocumentRequestKind.native(.contact)
        XCTAssertTrue(icon.accepts(bytes: 1))
        XCTAssertFalse(icon.accepts(bytes: 1, image: (4, 4)))
        XCTAssertFalse(icon.accepts(bytes: 0))
        XCTAssertFalse(icon.accepts(bytes: DocumentLimits.maximumInputBytes + 1))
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
        let long = DocumentMarkdownLockdown(imageWithAlt: String(repeating: "x", count: 4097), image: "")
        for (format, lockdown) in [(.inlineMarkdown, labels), (.streamingMarkdown, labels), (.outgoingMarkdown, nil), (.preparedMarkdown, nil), (.sanitizedHTML, nil), (.sanitizedRTF, nil), (.sanitizedRTFD, nil)] as [(DocumentTextFormat, DocumentMarkdownLockdown?)] {
            let request = DocumentRequestKind.text(format, lockdown)
            XCTAssertEqual([0, 1, DocumentTextPolicy.maximumInputBytes, DocumentTextPolicy.maximumInputBytes + 1].map { request.accepts(bytes: $0) }, [false, true, true, false], "\(format)")
        }
        for (format, lockdown) in [(.rtf, nil), (.rtfd, nil), (.html, nil), (.markdown, nil), (.sanitizedMarkdown, nil), (.sanitizedHTML, labels), (.preparedMarkdown, labels), (.outgoingMarkdown, labels), (.inlineMarkdown, long)] as [(DocumentTextFormat, DocumentMarkdownLockdown?)] {
            XCTAssertFalse(DocumentRequestKind.text(format, lockdown).accepts(bytes: 1), "\(format)")
        }
    }
}
