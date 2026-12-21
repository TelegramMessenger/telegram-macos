import TelegramCore
import Postbox
import SwiftSignalKit

public protocol FolderSharingUIEnvironment: AnyObject {
    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError>
    func navigateToFilter(_ id: Int32)
}
