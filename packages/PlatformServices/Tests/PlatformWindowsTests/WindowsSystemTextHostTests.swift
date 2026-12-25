#if os(Windows)
import Foundation
@testable import PlatformWindows
import XCTest

final class WindowsSystemTextHostTests: XCTestCase {
    private let host = WindowsSystemTextHost()

    func testLanguagesAreListedOnce() {
        let languages = host.languages
        XCTAssertEqual(Set(languages).count, languages.count)
        XCTAssertFalse(languages.contains(""))
        XCTAssertGreaterThan(host.maximumSide, 1000)
    }

    func testAnEmptyPictureHasNoLines() throws {
        for language in host.languages {
            for (width, height) in [(1, 1), (300, 200)] {
                let page = host.read(WindowsTextPicture(width: width, height: height, gray: [UInt8](repeating: 255, count: width * height)), language: language)
                XCTAssertEqual(try XCTUnwrap(page).lines.count, 0)
            }
        }
    }

    func testWrongSizesAndLanguagesAreRefused() throws {
        let side = host.maximumSide, language = try host.languages.first.map { $0 } ?? { throw XCTSkip("Windows has no language for text recognition") }()
        for (count, width, height) in [(0, 0, 0), (3, 2, 2), (5, 2, 2), (4, -2, -2), (side + 1, side + 1, 1), (4, Int(Int32.max), Int(Int32.max)), (4, .max, 1)] {
            XCTAssertNil(host.read(WindowsTextPicture(width: width, height: height, gray: [UInt8](repeating: 0, count: count)), language: language))
        }
        for language in ["", "not a language", "tlh"] {
            XCTAssertNil(host.read(WindowsTextPicture(width: 10, height: 10, gray: [UInt8](repeating: 0, count: 100)), language: language))
        }
    }
}
#endif
