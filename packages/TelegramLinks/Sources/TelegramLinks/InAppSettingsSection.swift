public enum InAppSettingsSection : Equatable {
    case themes
    case devices(DevicesSubSection?)
    case folders(FoldersSubSection?)
    case privacy(PrivacySubSection?)
    case phone_privacy
    case enable_log
    case password
    case send_gift(SendGiftSubSection?)
    case ask_question
    case faq
    case privacy_policy
    case search
    case business(BusinessSubSection?)
    case stars(StarsSubSection?)
    case premium
    case language
    case translation(TranslationSubSection?)
    case ton
    case appearance(AppearanceSubSection?)
    case data(DataSubSection?)
    case notifications(NotificationsSubSection?)
    case calls(CallsSubSection?)
    case edit_profile(EditProfileSubSection?)
    case change_number
    case my_stories
    case my_profile
    case qr_code
    case power_saving
    case general
    case chat

    public enum CallsSubSection : String {
        case start_call = "start-call"
    }

    public enum EditProfileSubSection : String {
        case username = "username"
    }

    public enum DevicesSubSection : String {
        case terminate_sessions = "terminate-sessions"
        case auto_terminate = "auto-terminate"
    }

    public enum FoldersSubSection : String {
        case new = "new"
        case edit = "edit"
    }

    public enum SendGiftSubSection : String {
        case self_ = "self"
    }

    public enum BusinessSubSection : String {
        case do_not_hide_ads = "do-not-hide-ads"
    }

    public enum StarsSubSection : String {
        case top_up = "top-up"
        case stats = "stats"
        case gift = "gift"
        case earn = "earn"
    }

    public enum TranslationSubSection : String {
        case do_not_translate = "do-not-translate"
    }

    public enum PrivacySubSection : Equatable {
        case phone, last_seen, calls, p2p, forwards, profile_photos, bio, birthday, gifts, voice, invites
        case blocked, passcode, two_step, email
        case auto_delete(AutoDeleteSubSection?)
        case data_settings, saved_music

        public enum AutoDeleteSubSection : String {
            case delete_all = "delete-all"
        }

        public init?(rawValue: String, components: [String]) {
            let third = components.count > 2 ? components[2] : nil
            switch rawValue {
            case "phone", "phone-number": self = .phone
            case "last-seen": self = .last_seen
            case "calls": self = .calls
            case "p2p": self = .p2p
            case "forwards": self = .forwards
            case "profile-photos": self = .profile_photos
            case "bio": self = .bio
            case "birthday": self = .birthday
            case "gifts": self = .gifts
            case "voice": self = .voice
            case "invites": self = .invites
            case "blocked": self = .blocked
            case "passcode": self = .passcode
            case "two-step", "2sv": self = .two_step
            case "email", "login-email": self = .email
            case "auto-delete": self = .auto_delete(third.flatMap(AutoDeleteSubSection.init))
            case "data-settings", "active-websites": self = .data_settings
            case "saved-music": self = .saved_music
            default: return nil
            }
        }
    }

    public enum AppearanceSubSection : Equatable {
        case text_size, wallpapers, themes, color_theme
        case stickers_and_emoji(StickersSubSection?)

        public enum StickersSubSection : String {
            case emoji = "emoji"
        }

        public init?(rawValue: String, components: [String]) {
            let third = components.count > 2 ? components[2] : nil
            switch rawValue {
            case "text-size": self = .text_size
            case "wallpapers": self = .wallpapers
            case "themes": self = .themes
            case "color-theme": self = .color_theme
            case "stickers-and-emoji": self = .stickers_and_emoji(third.flatMap(StickersSubSection.init))
            default: return nil
            }
        }
    }

    public enum DataSubSection : Equatable {
        case storage, network, auto_download
        case proxy(ProxySubSection?)

        public enum ProxySubSection : String {
            case add = "add"
        }

        public init?(rawValue: String, components: [String]) {
            let third = components.count > 2 ? components[2] : nil
            switch rawValue {
            case "storage": self = .storage
            case "network", "usage": self = .network
            case "auto-download": self = .auto_download
            case "proxy": self = .proxy(third == "add-proxy" ? .add : third.flatMap(ProxySubSection.init))
            default: return nil
            }
        }
    }

    public enum NotificationsSubSection : Equatable {
        case include_channels, include_muted_chats, count_unread_messages, sound, message_effect
        case badge, show, accounts, new_contacts, reset
        case private_chats(ChatNotificationSubSection?)
        case groups(ChatNotificationSubSection?)
        case channels(ChatNotificationSubSection?)
        case stories(StoriesNotificationSubSection?)
        case reactions(ReactionsNotificationSubSection?)

        public enum ChatNotificationSubSection : String {
            case edit = "edit"
            case show = "show"
            case preview = "preview"
            case sound = "sound"
            case add_exception = "add-exception"
            case delete_exceptions = "delete-exceptions"
        }

        public enum StoriesNotificationSubSection : String {
            case new = "new"
            case important = "important"
            case show_sender = "show-sender"
            case sound = "sound"
            case add_exception = "add-exception"
            case delete_exceptions = "delete-exceptions"
        }

        public enum ReactionsNotificationSubSection : String {
            case messages = "messages"
            case stories = "stories"
            case show_sender = "show-sender"
            case sound = "sound"
        }

        public init?(rawValue: String, components: [String]) {
            let third = components.count > 2 ? components[2] : nil
            switch rawValue {
            case "include-channels": self = .include_channels
            case "include-muted-chats": self = .include_muted_chats
            case "count-unread-messages": self = .count_unread_messages
            case "sound": self = .sound
            case "message-effect": self = .message_effect
            case "badge": self = .badge
            case "show": self = .show
            case "accounts": self = .accounts
            case "new-contacts": self = .new_contacts
            case "reset": self = .reset
            case "stories": self = .stories(third.flatMap(StoriesNotificationSubSection.init))
            case "reactions": self = .reactions(third.flatMap(ReactionsNotificationSubSection.init))
            case "private-chats": self = .private_chats(third.flatMap(ChatNotificationSubSection.init))
            case "groups": self = .groups(third.flatMap(ChatNotificationSubSection.init))
            case "channels": self = .channels(third.flatMap(ChatNotificationSubSection.init))
            default: return nil
            }
        }
    }

    public init?(rawValue: String) {
        let components = rawValue.split(separator: "/").map(String.init)
        guard let first = components.first else { return nil }
        let second = components.count > 1 ? components[1] : nil

        switch first {
        case "themes": self = .themes
        case "devices": self = .devices(second.flatMap(DevicesSubSection.init))
        case "folders": self = .folders(second == "create" ? .new : second.flatMap(FoldersSubSection.init))
        case "privacy": self = .privacy(second.flatMap { PrivacySubSection(rawValue: $0, components: components) })
        case "auto_delete": self = .privacy(.auto_delete(nil))
        case "login_email": self = .privacy(.email)
        case "phone_privacy": self = .phone_privacy
        case "enable_log": self = .enable_log
        case "password": self = .password
        case "send-gift": self = .send_gift(second.flatMap(SendGiftSubSection.init))
        case "ask-question": self = .ask_question
        case "faq": self = .faq
        case "privacy-policy": self = .privacy_policy
        case "search": self = .search
        case "business": self = .business(second.flatMap(BusinessSubSection.init))
        case "stars": self = .stars(second.flatMap(StarsSubSection.init))
        case "premium": self = .premium
        case "language": self = second == "do-not-translate" ? .translation(.do_not_translate) : .language
        case "translation": self = .translation(second.flatMap(TranslationSubSection.init))
        case "ton": self = .ton
        case "appearance": self = .appearance(second.flatMap { AppearanceSubSection(rawValue: $0, components: components) })
        case "data": self = .data(second.flatMap { DataSubSection(rawValue: $0, components: components) })
        case "notifications": self = .notifications(second.flatMap { NotificationsSubSection(rawValue: $0, components: components) })
        case "calls": self = .calls(second.flatMap(CallsSubSection.init))
        case "profile-color", "profile-photo": self = .edit_profile(nil)
        case "edit-profile", "edit_profile", "edit": self = second == "change-number" ? .change_number : .edit_profile(second.flatMap(EditProfileSubSection.init))
        case "change-number", "change_number": self = .change_number
        case "my-stories": self = .my_stories
        case "my-profile": self = .my_profile
        case "qr-code": self = .qr_code
        case "power-saving": self = .power_saving
        case "chat": self = .chat
        default: return nil
        }
    }
}

public enum ChatInitialActionBehavior : Equatable {
    case none
    case automatic
    case interactive
}
