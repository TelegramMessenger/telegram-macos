import Foundation
import TelegramCore

func chatListFolderSelectionIsLocked(_ data: FilterData, selectsAnotherFolder: Bool, isPremium: Bool, freeLimit: Int) -> Bool {
    guard selectsAnotherFolder, !isPremium, let index = data.tabs.firstIndex(of: data.filter) else {
        return false
    }
    return index > freeLimit
}
