import XCTest
@testable import GalleryRules

final class GalleryPhotoCaptionTests: XCTestCase {
    func testOneLeadingLineBreakIsDropped() {
        for (caption, expected) in [("\nA photo", "A photo"), ("\n\nA photo", "\nA photo"), ("A\nphoto", "A\nphoto"), ("\n", ""), ("", "")] {
            XCTAssertEqual(GalleryPhotoCaption.trimmed(caption), expected)
        }
    }
}
