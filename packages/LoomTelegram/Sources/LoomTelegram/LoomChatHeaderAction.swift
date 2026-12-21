public enum LoomChatHeaderAction: String {
    case requestChat, dismissPendingRequests, openPendingRequests
    case dismissPromo, openPromo
    case toggleTranslation, translationMenu
    case botManagerAvatar, manageBot
    case botAdMenu, dismissBotAd, openBotAd
    case joinGroupCall
    case dismissPinned, activatePinnedButton, openPinned
    case addContact, blockContact, unarchive, shareContact, reportSpam
    case setBotPhoto, call, toggleForum, search, clusterMenu, sidePanel, infoPanel
    case previousSearchResult, nextSearchResult, searchFrom, searchCalendar, cancelSearch
    case openAvatar, openTitle, goBack, profilePremium
    case toggleMonoforum, selectMonoforum, monoforumMenu
    case selectSearchTag, hidePinned
    case botSettingsManage
}
