import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageDocument
@testable import LockdownMode

final class InstantPageEmbedLockdownTests: XCTestCase {
    private let suite = "InstantPageEmbedLockdownTests-\(UUID().uuidString)"

    override func setUp() {
        super.setUp()
        LockdownMode.defaults = UserDefaults(suiteName: suite)!
        LockdownMode.isEnabled = true
    }

    override func tearDown() {
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = .standard
        super.tearDown()
    }

    func testABlockedEmbedIsLeftOutOfThePage() {
        func source() -> InstantPageSource {
            let block = InstantPageBlock.webEmbed(url: "https://example.com", html: nil, dimensions: nil, caption: InstantPageCaption(text: .empty, credit: .empty), stretchToWidth: false, allowScrolling: true, coverId: nil)
            return InstantPageSource(page: InstantPage(blocks: [block], media: [:], isComplete: true, rtl: false, url: "", views: nil), webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
        }
        LockdownMode.setRule(.never, for: .webEmbeds)
        let blocked = source()
        XCTAssertTrue(blocked.embeds.isEmpty)
        XCTAssertEqual(blocked.blocks.first?.asRecord?["blocked"], true)
        XCTAssertNil(blocked.blocks.first?.asRecord?["tile"])
        LockdownMode.setRule(.allow, for: .webEmbeds)
        let allowed = source()
        XCTAssertEqual(allowed.embeds.count, 1)
        XCTAssertNil(allowed.blocks.first?.asRecord?["blocked"])
    }
}
