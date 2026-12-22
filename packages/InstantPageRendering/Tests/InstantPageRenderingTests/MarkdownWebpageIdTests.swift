import Postbox
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class MarkdownWebpageIdTests: XCTestCase {
    func testEachMarkdownFileHasItsOwnPageId() {
        let first = markdownWebpageId(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1))
        let second = markdownWebpageId(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 2))

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first, markdownWebpageId(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1)))
        XCTAssertEqual(first.namespace, Namespaces.Media.LocalWebpage)
    }
}
