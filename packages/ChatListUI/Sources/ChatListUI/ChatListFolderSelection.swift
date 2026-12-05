import Foundation
import TelegramCore

func chatListFolderSelectionIsLocked(_ data: FilterData, selectsAnotherFolder: Bool, isPremium: Bool, freeLimit: Int) -> Bool {
    guard selectsAnotherFolder, !isPremium, let index = data.tabs.firstIndex(of: data.filter) else {
        return false
    }
    return index > freeLimit
}

func chatListFolderUpdatesPollId(for filter: ChatListFilter) -> Int32? {
    guard case let .filter(folderId, _, _, data) = filter, data.isShared else {
        return nil
    }
    return folderId
}
