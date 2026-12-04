import XCTest
import AppKit
@testable import LoomNative

final class TextMarkOrderTests: XCTestCase {
    private func scalars(_ values: [UInt32]) -> String {
        var view = String.UnicodeScalarView()
        for value in values {
            view.append(Unicode.Scalar(value)!)
        }
        return String(view)
    }

    private func values(_ string: String) -> [UInt32] {
        return string.unicodeScalars.map { $0.value }
    }

    func testOrdinaryTextIsReturnedAsIs() {
        let samples = ["plain ascii text", "مَرْحَبًا بِكُمْ فِي الْقَنَاةِ", "שָׁלוֹם עוֹלָם", "e\u{301} é ก\u{E34}\u{E4C}"]
        for sample in samples {
            XCTAssertEqual(sample.normalizedMarkOrder, sample)
            let attributed = NSAttributedString(string: sample, attributes: [.foregroundColor: NSColor.red])
            XCTAssertTrue(attributed.normalizedMarkOrder === attributed)
        }
    }

    func testShortRunKeepsOrder() {
        let source = "\u{062D}" + scalars([0x064F, 0x06D8, 0x064E, 0x06EA])
        XCTAssertEqual(source.normalizedMarkOrder, source)
        let attributed = NSAttributedString(string: source)
        XCTAssertTrue(attributed.normalizedMarkOrder === attributed)
    }

    func testLongRunIsSortedByCombiningClass() {
        let source = "\u{062D}\u{064F}\u{06D8}\u{064E}\u{06EA}\u{06E7}\u{064E}\u{06DB}\u{06EA}"
        let result = source.normalizedMarkOrder
        XCTAssertEqual(values(result), [0x062D, 0x064E, 0x064E, 0x064F, 0x06EA, 0x06EA, 0x06D8, 0x06E7, 0x06DB])
        XCTAssertEqual(result.utf16.count, source.utf16.count)
        XCTAssertEqual(result.decomposedStringWithCanonicalMapping, source.decomposedStringWithCanonicalMapping)
    }

    func testAlreadySortedLongRunIsReturnedAsIs() {
        let source = "\u{062D}" + scalars([0x064E, 0x064E, 0x064F, 0x06EA, 0x06EA, 0x06D8])
        XCTAssertEqual(source.normalizedMarkOrder, source)
        let attributed = NSAttributedString(string: source)
        XCTAssertTrue(attributed.normalizedMarkOrder === attributed)
    }

    func testAttributedStringKeepsAttributesAndLength() {
        let prefix = "red text "
        let run = "\u{062D}\u{064F}\u{06D8}\u{064E}\u{06EA}\u{06E7}\u{064E}\u{06DB}\u{06EA}"
        let suffix = " blue text"
        let source = NSMutableAttributedString(string: prefix + run + suffix)
        let prefixLength = (prefix as NSString).length
        let runLength = (run as NSString).length
        let suffixLength = (suffix as NSString).length
        source.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: prefixLength))
        source.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: prefixLength + runLength, length: suffixLength))

        let result = source.normalizedMarkOrder
        XCTAssertFalse(result === source)
        XCTAssertEqual(result.length, source.length)
        XCTAssertEqual(result.string, prefix + run.normalizedMarkOrder + suffix)

        var redRange = NSRange()
        let red = result.attribute(.foregroundColor, at: 0, effectiveRange: &redRange) as? NSColor
        XCTAssertEqual(red, NSColor.red)
        XCTAssertEqual(redRange, NSRange(location: 0, length: prefixLength))

        var blueRange = NSRange()
        let blue = result.attribute(.foregroundColor, at: prefixLength + runLength, effectiveRange: &blueRange) as? NSColor
        XCTAssertEqual(blue, NSColor.blue)
        XCTAssertEqual(blueRange, NSRange(location: prefixLength + runLength, length: suffixLength))
    }

    func testSupplementaryPlaneMarks() {
        let source = scalars([0x61, 0x1D167, 0x0301, 0x1D167, 0x0316, 0x0301, 0x0316, 0x62])
        let expected = scalars([0x61, 0x1D167, 0x1D167, 0x0316, 0x0316, 0x0301, 0x0301, 0x62])
        let result = source.normalizedMarkOrder
        XCTAssertEqual(result, expected)
        XCTAssertEqual(result.utf16.count, source.utf16.count)
        XCTAssertEqual(result.decomposedStringWithCanonicalMapping, source.decomposedStringWithCanonicalMapping)

        let attributed = NSAttributedString(string: "x" + source + "y").normalizedMarkOrder
        XCTAssertEqual(attributed.string, "x" + expected + "y")
        XCTAssertEqual(attributed.length, source.utf16.count + 2)
    }

    func testVeryLongRun() {
        let cycle: [UInt32] = Array(0x064B ... 0x0652) + Array(0x06D6 ... 0x06DC)
        var list: [UInt32] = [0x062D]
        for index in 0 ..< 4096 {
            list.append(cycle[index % cycle.count])
        }
        let source = scalars(list)
        let result = source.normalizedMarkOrder
        XCTAssertEqual(result.utf16.count, source.utf16.count)
        XCTAssertEqual(result.unicodeScalars.count, 4097)
        XCTAssertEqual(result.decomposedStringWithCanonicalMapping, source.decomposedStringWithCanonicalMapping)
        let attributed = NSAttributedString(string: source).normalizedMarkOrder
        XCTAssertEqual(attributed.length, source.utf16.count)
    }

    func testAttributesTravelWithTheirMarks() {
        let source = NSMutableAttributedString(string: "x\u{064F}\u{06D8}\u{064E}\u{06EA}\u{06E7}\u{064E}", attributes: [.foregroundColor: NSColor.gray])
        source.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 4, length: 3))
        let result = source.normalizedMarkOrder
        XCTAssertEqual(result.length, source.length)
        let string = result.string as NSString
        for index in 1 ..< result.length {
            let unit = string.character(at: index)
            let color = result.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
            let expected: NSColor = unit == 0x06EA || unit == 0x06E7 || (unit == 0x064E && index == 1) ? NSColor.red : NSColor.gray
            if unit == 0x064E { continue }
            XCTAssertEqual(color, expected, String(unit, radix: 16))
        }
        let redCount = (1 ..< result.length).filter { (result.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? NSColor) == NSColor.red }.count
        XCTAssertEqual(redCount, 3)
    }
}
