import TelegramCore
import LoomApp; import FoundationUtils; import Colors
import XCTest
@testable import ChatListUI

final class ChatListSearchCaptionLayoutTests: XCTestCase {
    func testCollapsedArchiveTakesAWholeRowInTheNarrowList() {
        let context = SearchCaptionTestContext(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let archive = ChatListRowItem(CGSize(width: 90, height: 70), context: context, stableId: .groupId(.archive), pinnedType: .none, groupId: .archive, messages: [], unreadCount: 0, hideStatus: .collapsed)
        XCTAssertEqual([LoomSplitState.dual, .minimisize].map { context.split = $0; return archive.height }, [35, 70])
    }
}

final class SearchCaptionTestContext: TestAccountContext {
    private var settings = ContentSettings.default, config = ContentSettingsConfiguration.default
    init(peerId: EnginePeer.Id) { super.init(peerId: peerId, strict: true) }
    var split = LoomSplitState.single
    override var layout: LoomSplitState { split }
    override var timeDifference: TimeInterval { 0 }
    override var isFrozen: Bool { false }
    override var contentSettings: ContentSettings { get { settings } set { settings = newValue } }
    override var contentConfig: ContentSettingsConfiguration { get { config } set { config = newValue } }
}
