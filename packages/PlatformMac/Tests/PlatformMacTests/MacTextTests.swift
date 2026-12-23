import CoreText
import PDFKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacTextTests: XCTestCase {
    func testASpaceKeepsItsSizeInALine() throws {
        let space = try XCTUnwrap(CTRunDelegate.space(ascent: 120, descent: 50, width: 40))
        let text = NSAttributedString(string: "\u{fffc}", attributes: [.init(kCTRunDelegateAttributeName as String): space])
        var ascent: CGFloat = 0, descent: CGFloat = 0
        XCTAssertEqual(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), &ascent, &descent, nil), 40)
        XCTAssertEqual([ascent, descent], [120, 50])
    }

    func testTextContinuesOnTheNextPageUntilALimitIsReached() throws {
        let text = NSAttributedString(string: (1 ... 60).map { "Line \($0)" }.joined(separator: "\n"), attributes: [.font: NSFont.systemFont(ofSize: 12)])
        func pdf(pages: Int = 100, bytes: Int = 1 << 24) -> Data? {
            MacPlatform().pdf(of: text, layout: PlatformPDFLayout(page: CGSize(width: 200, height: 160), margin: 20, maximumPages: pages, maximumBytes: bytes))
        }
        let document = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(pdf())))
        XCTAssertGreaterThan(document.pageCount, 1)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 200, height: 160))
        XCTAssertEqual(document.page(at: document.pageCount - 1)?.string?.contains("Line 60"), true)
        XCTAssertNotNil(pdf(pages: document.pageCount))
        XCTAssertNil(pdf(pages: document.pageCount - 1))
        XCTAssertNil(pdf(bytes: 100))
    }
}
