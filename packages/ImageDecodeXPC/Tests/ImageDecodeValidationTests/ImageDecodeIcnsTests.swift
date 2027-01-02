import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodeIcnsTests: XCTestCase {
    func testReadsASliceFromItsOwnStart() {
        let header = Data("icns".utf8) + validationBigEndianBytes(19)
        let element = Data("ic07".utf8) + validationBigEndianBytes(11) + Data("128".utf8)
        let slice = (Data([1, 2, 3]) + header + element).dropFirst(3)
        XCTAssertEqual(ImageDecodeIcns.representation(in: slice, pixels: 60), Data("128".utf8))
    }
}
