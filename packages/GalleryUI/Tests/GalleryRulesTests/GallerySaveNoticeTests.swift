import SwiftSignalKit
import XCTest
@testable import GalleryRules

final class GallerySaveNoticeTests: XCTestCase {
    func testSuccessNoticeNeedsASavedFile() {
        func events(path: String?) -> [String] {
            var events: [String] = []
            let success = Signal<Void, NoError> { subscriber in
                events.append("success")
                subscriber.putCompletion()
                return EmptyDisposable
            }
            _ = saveNotice(after: .single(path), success: success, failure: { events.append("failure") }).start()
            return events
        }
        XCTAssertEqual(events(path: "/tmp/photo.jpeg"), ["success"])
        XCTAssertEqual(events(path: nil), ["failure"])
    }
}
