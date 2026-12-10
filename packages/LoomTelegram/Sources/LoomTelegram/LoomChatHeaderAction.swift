public enum LoomChatHeaderAction: String, CaseIterable {
    case requestChat
    case removeFee
    case dismissPendingRequests
    case openPendingRequests
    case dismissPromo
    case openPromo
    case toggleTranslation
    case translationMenu
    case botManagerAvatar
    case toggleBotPaused
    case botSettingsMenu
    case manageBot
    case botAdMenu
    case dismissBotAd
    case openBotAd
    case openBotAdMedia
    case joinGroupCall
    case dismissPinned
    case activatePinnedButton
    case openPinned
    case pinnedMenu
    case addContact
    case blockContact
    case unarchive
    case shareContact
    case reportSpam
    case setBotPhoto
    case call
    case toggleForum
    case search
    case clusterMenu
    case sidePanel
    case previousSearchResult
    case nextSearchResult
    case searchFrom
    case searchCalendar
    case cancelSearch
    case openAvatar
    case openTitle
    case goBack
    case profilePremium
    case unlockSearchTags
    case searchTagsPremium
    case toggleMonoforum
    case selectMonoforum
    case monoforumMenu
    case moveMonoforum
    case selectSearchTag
    case searchTagMenu

    var parameters: [String] {
        switch self {
        case .selectMonoforum, .monoforumMenu:
            return ["namespace", "index"]
        case .moveMonoforum:
            return ["namespace", "from", "to"]
        case .selectSearchTag, .searchTagMenu:
            return ["namespace", "fileId"]
        default:
            return ["namespace"]
        }
    }
}
