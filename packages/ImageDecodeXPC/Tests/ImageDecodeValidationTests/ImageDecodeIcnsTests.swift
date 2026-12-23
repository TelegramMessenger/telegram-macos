import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodeIcnsTests: XCTestCase {
    private func word(_ value: Int) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private func element(_ type: String, _ body: String, length: Int? = nil) -> [UInt8] {
        Array(type.utf8) + word(length ?? body.utf8.count + 8) + Array(body.utf8)
    }

    private func container(_ elements: [[UInt8]], magic: String = "icns") -> Data {
        let body = elements.flatMap { $0 }
        return Data(Array(magic.utf8) + word(body.count + 8) + body)
    }

    private func picture(_ data: Data, _ pixels: Int) -> String? {
        ImageDecodeIcns.representation(in: data, pixels: pixels).map { String(decoding: $0, as: UTF8.self) }
    }

    func testPicksTheSmallestPictureThatIsLargeEnough() {
        let icon = container([element("ic10", "1024"), element("ic07", "128"), element("icp4", "16"), element("ic09", "512")])
        for (pixels, expected) in [(1, "16"), (16, "16"), (17, "128"), (128, "128"), (129, "512"), (513, "1024"), (1024, "1024")] {
            XCTAssertEqual(picture(icon, pixels), expected, "\(pixels)")
        }
        XCTAssertNil(picture(icon, 1025))
    }

    func testKeepsTheFirstNonemptyPictureAtTheSameSize() {
        XCTAssertEqual(picture(container([element("ic08", ""), element("ic13", "retina"), element("ic08", "plain")]), 200), "retina")
        XCTAssertEqual(picture(container([element("ic08", "plain"), element("ic13", "retina")]), 200), "plain")
    }

    func testSkipsUnknownElements() {
        let icon = container([element("TOC ", "table"), element("\u{1}\u{2}\u{3}\u{4}", ""), element("ic07", "128"), element("icp6", ""), element("info", "plist")])
        XCTAssertEqual(picture(icon, 60), "128")
    }

    func testRejectsOtherData() {
        XCTAssertNil(picture(Data(), 16))
        XCTAssertNil(picture(Data("icns".utf8), 16))
        XCTAssertNil(picture(container([]), 16))
        XCTAssertNil(picture(container([element("ic07", "")]), 16))
        XCTAssertNil(picture(container([element("ic07", "128")], magic: "ICNS"), 16))
    }

    func testStopsAtAMalformedLength() {
        let first = element("ic09", "512")
        for length in [0, 7, 12, 0x7fff_ffff, 0xffff_ffff] {
            let icon = container([first, element("ic07", "128", length: length)])
            XCTAssertEqual(picture(icon, 60), "512", "\(length)")
        }
        XCTAssertEqual(picture(container([first, Array("ic07".utf8)]), 60), "512")
    }

    func testReadsASliceFromItsOwnStart() {
        let icon = container([element("ic07", "128")])
        XCTAssertEqual(picture((Data([1, 2, 3]) + icon).dropFirst(3), 60), "128")
    }
}
