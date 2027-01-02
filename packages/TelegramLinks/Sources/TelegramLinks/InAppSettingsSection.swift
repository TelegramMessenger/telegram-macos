public enum InAppSettingsSection: Equatable {
    case page(String, focus: String? = nil)
    case category(String, focus: String, stories: Bool)
    case selectivePrivacy(String)
    case business(focus: String)
    case editProfile(focus: String)
    case general
    case wallpapers
    case terminateSessions
    case folders
    case newFolder
    case password
    case loginEmail
    case autoDelete
    case enable_log
    case sendGift
    case giftToSelf
    case askQuestion
    case faq
    case privacyPolicy
    case search
    case stars
    case topUp
    case starStats
    case giftStars
    case earnStars
    case premium
    case ton
    case proxy
    case addProxy
    case calls
    case startCall
    case changeNumber
    case myStories
    case myProfile
    case qrCode
    case chat
}

public enum ChatInitialActionBehavior : Equatable {
    case none
    case automatic
    case interactive
}
