import Foundation
import TelegramCore
import LoomApp; import FoundationUtils; import Colors

final class SearchCaptionTestContext: TestAccountContext {
    private var settings = ContentSettings.default, config = ContentSettingsConfiguration.default
    init(peerId: EnginePeer.Id) { super.init(peerId: peerId, strict: true) }
    override var layout: LoomSplitState { .single }
    override var timeDifference: TimeInterval { 0 }
    override var isFrozen: Bool { false }
    override var contentSettings: ContentSettings { get { settings } set { settings = newValue } }
    override var contentConfig: ContentSettingsConfiguration { get { config } set { config = newValue } }
}
