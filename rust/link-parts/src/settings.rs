use crate::text::split;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Settings {
    Page(&'static str, Option<&'static str>),
    Category { name: &'static str, focus: &'static str, stories: bool },
    SelectivePrivacy(&'static str),
    Business(&'static str),
    EditProfile(&'static str),
    General,
    Wallpapers,
    Devices,
    TerminateSessions,
    Privacy,
    Passcode,
    TwoStep,
    Folders,
    NewFolder,
    Password,
    LoginEmail,
    AutoDelete,
    EnableLog,
    SendGift { stars: bool },
    GiftToSelf,
    AskQuestion,
    Faq,
    PrivacyPolicy,
    Search,
    Stars { ton: bool, top_up: bool },
    StarStats,
    EarnStars,
    Premium,
    Proxy,
    AddProxy,
    Calls,
    StartCall,
    ChangeNumber,
    MyStories,
    MyProfile,
    QrCode,
    Chat,
}

pub(crate) fn destination(path: &str) -> Settings {
    use Settings::*;
    let mut pieces = split(path, '/').filter(|part| !part.is_empty());
    let mut next = || pieces.next().unwrap_or_default();
    let (section, item, row) = (next(), next(), next());
    match section {
        "themes" => Page("settings.appearance", None),
        "appearance" => match item {
            "text-size" => Page("settings.appearance", Some("theme_text_size")),
            "themes" => Page("settings.appearance", Some("theme_list")),
            "color-theme" => Page("settings.appearance", Some("theme_accent_list")),
            "stickers-and-emoji" => match row {
                "trending" => Page("stickers.featured", None),
                "archived" => Page("stickers.archived", None),
                "suggest-by-emoji" => Page("stickers.installed", Some("suggest")),
                "dynamic-order" => Page("stickers.installed", Some("dynamicPackOrder")),
                "large-emoji" => Page("settings.general", Some("bigEmoji")),
                "emoji" if next() == "quick-reaction" => Page("stickers.installed", Some("quickReaction")),
                _ => Page("stickers.installed", None),
            },
            "your-color" => Page("settings.appearance", Some("name_color")),
            "night-mode" => Page("settings.appearance", Some("theme_night_mode")),
            "auto-night-mode" => Page("settings.autonight", None),
            "app-icon" => Page("settings.appearance", Some("dock_icon")),
            "wallpapers" => Wallpapers,
            _ => Page("settings.appearance", None),
        },
        "devices" => match item {
            "auto-terminate" => Page("settings.sessions", Some("ttl")),
            "terminate-sessions" => TerminateSessions,
            _ => Devices,
        },
        "folders" if matches!(item, "new" | "create") => NewFolder,
        "folders" => Folders,
        "privacy" => match item {
            "blocked" => Page("settings.blocked", None),
            "passcode" => Passcode,
            "data-settings" | "active-websites" => Page("sessions.websites", None),
            "two-step" | "2sv" => TwoStep,
            "email" | "login-email" => LoginEmail,
            "auto-delete" => AutoDelete,
            "phone" | "phone-number" => SelectivePrivacy("phoneNumber"),
            "last-seen" => SelectivePrivacy("presence"),
            "calls" | "p2p" => SelectivePrivacy("voiceCalls"),
            "forwards" => SelectivePrivacy("forwards"),
            "profile-photos" => SelectivePrivacy("profilePhoto"),
            "bio" => SelectivePrivacy("bio"),
            "birthday" => SelectivePrivacy("birthday"),
            "gifts" => SelectivePrivacy("gifts"),
            "voice" => SelectivePrivacy("voiceMessages"),
            "invites" => SelectivePrivacy("groupInvitations"),
            "saved-music" => SelectivePrivacy("savedMusic"),
            _ => Privacy,
        },
        "auto_delete" => AutoDelete,
        "login_email" => LoginEmail,
        "phone_privacy" => SelectivePrivacy("phoneNumber"),
        "password" => Password,
        "enable_log" => EnableLog,
        "send-gift" if item == "self" => GiftToSelf,
        "send-gift" => SendGift { stars: false },
        "ask-question" => AskQuestion,
        "faq" => Faq,
        "privacy-policy" => PrivacyPolicy,
        "search" => Search,
        "business" => Business(if item == "do-not-hide-ads" { "toggle_ads" } else { "" }),
        "stars" => match item {
            "top-up" => Stars { ton: false, top_up: true },
            "stats" => StarStats,
            "gift" => SendGift { stars: true },
            "earn" => EarnStars,
            _ => Stars { ton: false, top_up: false },
        },
        "premium" => Premium,
        "language" | "translation" if item == "do-not-translate" => Page("settings.language", Some("doNotTranslate")),
        "language" if item == "translate-chats" => Page("settings.language", Some("translateChats")),
        "language" => Page("settings.language", None),
        "translation" => Page("settings.language", Some("")),
        "ton" | "grams" => Stars { ton: true, top_up: false },
        "data" => match item {
            "storage" => Page("storage.usage", None),
            "network" | "usage" => Page("settings.network_usage", None),
            "auto-download" => Page("settings.data_storage", Some("reset")),
            "proxy" if matches!(row, "add" | "add-proxy") => AddProxy,
            "proxy" => Proxy,
            _ => Page("settings.data_storage", None),
        },
        "notifications" => notifications(item, row),
        "calls" if item == "start-call" => StartCall,
        "calls" => Calls,
        "profile-color" | "profile-photo" => EditProfile(""),
        "edit-profile" | "edit_profile" | "edit" => match item {
            "change-number" => ChangeNumber,
            "username" => EditProfile("username"),
            "bio" => EditProfile("about"),
            "birthday" => EditProfile("birthday"),
            "your-color" => EditProfile("name_color"),
            "channel" => EditProfile("personal_channel"),
            "add-account" => EditProfile("add_account"),
            "log-out" => EditProfile("logout"),
            _ => EditProfile(""),
        },
        "change-number" | "change_number" => ChangeNumber,
        "my-stories" => MyStories,
        "my-profile" => MyProfile,
        "qr-code" => QrCode,
        "power-saving" => Page("settings.litemode", None),
        "chat" => Chat,
        _ => General,
    }
}

fn notifications(item: &str, row: &str) -> Settings {
    let focus = match item {
        "private-chats" | "groups" | "channels" | "stories" => {
            let name = match item {
                "private-chats" => "privateChats",
                "groups" => "groupChats",
                "channels" => "channels",
                _ => "stories",
            };
            let stories = item == "stories";
            let focus = match row {
                "show" if !stories => "enabled",
                "new" if stories => "enabled",
                "preview" if !stories => "previews",
                "show-sender" if stories => "previews",
                "important" if stories => "important",
                "sound" => "sound",
                "add-exception" => "addException",
                "delete-exceptions" => "deleteAll",
                _ => "",
            };
            return Settings::Category { name, focus, stories };
        }
        "reactions" => {
            let focus = match row {
                "messages" => "messages",
                "show-sender" => "showSender",
                "sound" => "sound",
                _ => "",
            };
            return Settings::Page("settings.reactionnotifications", Some(focus));
        }
        "include-channels" => "includeChannels",
        "include-muted-chats" => "includeMutedChats",
        "count-unread-messages" => "unreadCountCategory",
        "sound" => "tone",
        "message-effect" => "messageEffect",
        "badge" => "badgeEnabled",
        "show" => "messagePreviews",
        "accounts" => "allAccounts",
        "new-contacts" => "joinedNotifications",
        "reset" => "reset",
        _ => "",
    };
    Settings::Page("settings.notifications", Some(focus))
}
