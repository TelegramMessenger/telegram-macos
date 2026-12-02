import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit

public enum FolderSharingPremiumLimit {
    case folders, sharedFolders, sharedInvites, channels
}

public protocol FolderSharingUIEnvironment: AnyObject {
    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError>
    func navigateToFilter(_ id: Int32)
    func showPremiumLimit(_ limit: FolderSharingPremiumLimit)
    func showInactiveChannels()
    func copyToClipboard(_ text: String)
    func shareLink(_ link: String)
    func promptLinkName(initialText: String, callback: @escaping (String) -> Void)
    func alert(_ text: String)
    func showText(_ text: String, title: String?)
    func confirm(header: String?, information: String?, ok: String?, successHandler: @escaping () -> Void)
}

extension FolderSharingUIEnvironment {
    func confirmAction(header: String? = nil, information: String?, ok: String? = nil, successHandler: @escaping () -> Void) {
        confirm(header: header, information: information, ok: ok, successHandler: successHandler)
    }

    func notify(_ text: String, title: String? = nil) {
        showText(text, title: title)
    }
}
