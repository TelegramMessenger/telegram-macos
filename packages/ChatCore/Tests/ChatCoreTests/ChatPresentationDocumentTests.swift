import Foundation
import LoomCompiler
import PlatformServices
import XCTest
@testable import ChatCore

final class ChatPresentationDocumentTests: XCTestCase {
    func testDatesAreWrittenInTheRegionOfTheSystem() throws {
        let document = try LoomCompiler.compile("state date = \"\"\non written(time) { date = formatDate(time, \"dateTimeSeconds\") }\nRect()", trust: .app), time = 1_766_574_000
        let formatter = DateFormatter()
        (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (SystemLanguage.formats, .medium, .medium)
        XCTAssertEqual(ChatPresentationDocument(id: "dates", document: document).value("written", [.int(time)], slot: "date")?.asString,
                       formatter.string(from: Date(timeIntervalSince1970: TimeInterval(time))))
    }
}
