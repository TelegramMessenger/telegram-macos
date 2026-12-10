import CoreGraphics
import LoomCore
import XCTest
@testable import NoticeModals

final class HostedTextNoticeTests: XCTestCase {
    func testHostedTextNoticeSizesItsNativePaneAndExposesLabelMetrics() {
        let body = HostedTextNoticeLoomLibrary.Label(size: CGSize(width: 200, height: 30), text: "Body", generation: 1, accessibilityValue: "Body")
        let title = HostedTextNoticeLoomLibrary.Label(size: CGSize(width: 120, height: 16), text: "", generation: nil, accessibilityValue: nil)

        let plain = HostedTextNoticeLoomLibrary.Content(title: nil, body: body)
        XCTAssertEqual(plain.size, CGSize(width: 220, height: 50))
        XCTAssertEqual(body.record, .record([
            "width": .double(200),
            "height": .double(30),
            "text": .string("Body"),
            "generation": .int(1),
            "spoken": .string("Body"),
        ]))

        let titled = HostedTextNoticeLoomLibrary.Content(title: title, body: body)
        XCTAssertEqual(titled.size, CGSize(width: 220, height: 71))
        XCTAssertEqual(title.record, .record([
            "width": .double(120),
            "height": .double(16),
            "text": .string(""),
            "generation": .null,
            "spoken": .null,
        ]))
    }
}
