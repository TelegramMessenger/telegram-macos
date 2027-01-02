import XCTest
@testable import FoundationUtils

final class QRCodeEncoderTests: XCTestCase {
    func testTextAndBytesKeepCorrectionLevelsAndPackedRows() throws {
        let text = "https://t.me/telegram"
        let levels: [(QRCodeEncoder.Correction, Int, UInt64)] = [
            (.low, 25, 0x1844af3f6b066619), (.medium, 25, 0x6b6912838a6934a7),
            (.quartile, 29, 0xeef15965ede41682), (.high, 29, 0x308cf783c796c70d),
        ]
        XCTAssertEqual(levels.map(\.0), QRCodeEncoder.Correction.allCases)
        for (correction, size, expected) in levels {
            let code = try XCTUnwrap(QRCodeEncoder(text, correction: correction))
            XCTAssertEqual(QRCodeEncoder(Array(text.utf8), correction: correction), code)
            XCTAssertEqual(code.size, size)
            let digest = (0 ..< code.size * code.size).reduce(UInt64(14_695_981_039_346_656_037)) {
                ($0 ^ (code[$1 % code.size, $1 / code.size] ? 1 : 0)) &* 1_099_511_628_211
            }
            XCTAssertEqual(digest, expected, "\(correction)")
        }
    }

    func testTextAndBytesRefusalsAndLatinEncoding() throws {
        XCTAssertNil(QRCodeEncoder("", correction: .quartile))
        XCTAssertNil(QRCodeEncoder("Привет", correction: .quartile))
        XCTAssertNil(QRCodeEncoder([UInt8](), correction: .quartile))
        XCTAssertNil(QRCodeEncoder(String(repeating: "a", count: 1274), correction: .high))
        XCTAssertNil(QRCodeEncoder([UInt8](repeating: 97, count: 1274), correction: .high))
        let code = try XCTUnwrap(QRCodeEncoder("é", correction: .quartile))
        XCTAssertEqual(QRCodeEncoder([0xe9], correction: .quartile), code)
    }

    func testOutsideIsLight() throws {
        let code = try XCTUnwrap(QRCodeEncoder("a", correction: .low))
        XCTAssertTrue(code[0, 0])
        XCTAssertFalse(code[-1, 0])
        XCTAssertFalse(code[0, code.size])
    }
}
