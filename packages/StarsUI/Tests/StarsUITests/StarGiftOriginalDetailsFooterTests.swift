import InputDataUI
import LoomCore
import XCTest
@testable import StarsUI

final class StarGiftOriginalDetailsFooterTests: XCTestCase {
    func testBundledFooterMeasuresTheMessageAtTheAlertWidth() throws {
        let environment = DefaultEnvironment(strings: ["Gift.Unique.OriginalInfoWithText": "Gifted to %@ on %@ with comment %@."])
        let runtime = LoomRustSession(document: try StarGiftOriginalDetailsFooter.source.bundledDocument(), environment: environment, libraries: .standard, trust: .app)
        let details = Value.record([
            "recipient": .string("ليلى"), "recipientId": .int(2), "date": .int(1700000000), "now": .int(1800000000),
            "dates": .record(["h12": .bool(true), "monthFirst": .bool(true), "separator": .string("/")]),
            "text": .string(String(repeating: "A 🎁 with a spoiler ", count: 10)),
            "entities": .list([.record(["offset": .int(2), "length": .int(2), "type": .string("customEmoji"), "fileId": .string("3")])])
        ])
        let heights = try [260, 340, 431].map { width -> Double in
            XCTAssertTrue(runtime.handle("measure", [details, .int(width)]))
            return try XCTUnwrap(runtime.value(of: "measuredHeight")?.asDouble)
        }
        XCTAssertGreaterThan(heights[0], heights[2])
        XCTAssertGreaterThan(heights[2], 24)
    }
}
