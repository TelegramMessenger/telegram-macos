import TelegramCallsCore
import TelegramContext

public enum GroupCallUIController {
    public final class UIData {
        public let call: PresentationGroupCall
        public let peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager
        public init(call: PresentationGroupCall, peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager) {
            self.call = call
            self.peerMemberContextsManager = peerMemberContextsManager
        }
    }
}
