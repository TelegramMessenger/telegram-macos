import ChatListUI
import TelegramCore
import SwiftSignalKit
import FeatureScreensUI

extension AccountContext: FolderSharingUIEnvironment {
    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        return shareFolderPremiumLimits(context: self, current: current, links: links)
    }
}
