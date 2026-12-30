import SwiftSignalKit
import XCTest
@testable import GalleryRules

final class GallerySaveNoticeTests: XCTestCase {
    func testSuccessNoticeNeedsASavedFile() {
        func events(path: String?) -> [String] {
            var events: [String] = []
            saveNotice(after: .single(path), success: { events.append("success") }, failure: { events.append("failure") })
            return events
        }
        XCTAssertEqual(events(path: "/tmp/photo.jpeg"), ["success"])
        XCTAssertEqual(events(path: nil), ["failure"])
    }
}
