import PlatformServices
import XCTest
@testable import Strings

final class PrettySizedTests: XCTestCase {
    func testASizeTakesTheNextUnitAtTheBaseAndTheDecimalMarkOfTheRegion() {
        defer { SystemLanguage.refresh() }
        let cases: [(size: Int, digits: Int8, round: Bool, text: String)] = [
            (0, 1, false, "0 B"), (1023, 1, false, "1023 B"), (1024, 1, false, "1 KB"), (1536, 1, false, "1.5 KB"), (1_048_576, 1, false, "1 MB"),
            (1_048_550, 1, false, "1.0 MB"), (1_048_575, 1, false, "1.0 MB"), (1_073_741_000, 1, false, "1.0 GB"), (1_125_899_906_842_624, 1, false, "1024 TB"),
            (999_960, 1, true, "1.0 MB"), (999_000, 1, true, "999 KB"), (4000, 0, true, "4 KB"),
            (1_048_575, 2, false, "1.00 MB"), (1_048_575, 0, false, "1 MB"), (1_048_570, 2, false, "1023.99 KB"),
        ]
        for region in ["en-US", "de-DE"] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region))
            let mark = SystemLanguage.formats.decimalSeparator ?? "."
            for (size, digits, round, text) in cases { XCTAssertEqual(String.prettySized(with: size, afterDot: digits, round: round), text.replacingOccurrences(of: ".", with: mark), region) }
            XCTAssertEqual(String.prettySized(with: 2048, forceDecimal: true), "2\(mark)0 KB")
        }
        XCTAssertEqual(String.prettySized(with: 1_048_575, removeToken: true), "1.0")
        XCTAssertEqual(String.prettySized(with: Int64(2048), afterDot: 2, removeToken: true), "2.00")
    }
}
