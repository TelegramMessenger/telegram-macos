import Foundation
@testable import TranslationLanguages
import XCTest

final class TranslateURLTests: XCTestCase {
    func testQueryKeepsReservedCharactersInTheText() throws {
        let text = "a&b+c=d;e #f"
        let url = try XCTUnwrap(Translate.translationURL(text: text, from: nil, to: "en"))
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        let value = try XCTUnwrap(query.components(separatedBy: "&q=").last)
        XCTAssertEqual(value.removingPercentEncoding, text)
        XCTAssertFalse(value.contains(where: { "&+=;".contains($0) }))
    }
}
