public enum InAppSettingsSection: Equatable {
    case page(String, focus: String? = nil)
    case category(String, focus: String, stories: Bool)
    case selectivePrivacy(String)
    case business(focus: String)
    case editProfile(focus: String)
    case devices(DevicesSubSection?)
    case privacy(PrivacySubSection?)
    case password
    case change_number
    case enable_log
    case stars(ton: Bool, topUp: Bool)
    case sendGift(stars: Bool)
    case premium
    case general
    case shortcut(Shortcut)

    public enum DevicesSubSection {
        case terminate_sessions
    }

    public enum PrivacySubSection {
        case passcode
        case two_step
        case email
    }

    public enum Shortcut: String {
        case wallpapers
        case folders
        case newFolder
        case autoDelete
        case giftToSelf
        case askQuestion
        case faq
        case privacyPolicy
        case search
        case starStats
        case earnStars
        case proxy
        case addProxy
        case calls
        case startCall
        case myStories
        case myProfile
        case qrCode
        case chat
    }
}

public enum ChatInitialActionBehavior : Equatable {
    case none
    case automatic
    case interactive
}
