use telegram_link_parts::{Link, Named, Options, SendGrams, Wallpaper, scheme_link, web_link};

const ALL: Options = Options { has_context: true, has_open_info: true, has_source: false };
const NONE: Options = Options { has_context: false, has_open_info: false, has_source: false };
const ADDRESS: &str = "UQA4a56Xk3ZyZ8Hn0fbrkDsGqfvlBkq1pX9hC2uWhvbZcyGL";

fn web_with(path: &str, options: Options) -> Option<Link> {
    let whole = format!("https://t.me/{path}");
    web_link(&whole, whole.len() - path.len(), options)
}

fn web(path: &str) -> Option<Link> {
    web_with(path, ALL)
}

fn tg(address: &str) -> Option<Link> {
    scheme_link(&format!("tg://{address}"), ALL)
}

fn nothing() -> Option<Link> {
    Some(Link::Nothing)
}

fn gifts(value: SendGrams) -> Option<Link> {
    Some(Link::SendGrams(value))
}

#[test]
fn a_send_grams_link_reads_its_recipient_and_amount() {
    let name = |amount| SendGrams::ToName("monk".into(), amount);
    let to_address = format!("?to={ADDRESS}");
    let cases = [
        ("", SendGrams::Wallet),
        ("?to=@monk", name(None)),
        ("?to=%40monk", name(None)),
        (to_address.as_str(), SendGrams::ToAddress(ADDRESS.into(), None)),
        ("?to=@monk&amount=200", name(Some(200_000_000_000))),
        ("?to=@monk&amount=200.5", name(Some(200_500_000_000))),
        ("?to=@monk&amount=0.000000001", name(Some(1))),
        ("?amount=200", SendGrams::Invalid),
        ("?to=@monk&amount=200,5", SendGrams::Invalid),
        ("?to=@monk&amount=200.", SendGrams::Invalid),
        ("?to=@monk&amount=.5", SendGrams::Invalid),
        ("?to=@monk&amount=0", SendGrams::Invalid),
        ("?to=@monk&amount=-1", SendGrams::Invalid),
        ("?to=@monk&amount=1.0000000001", SendGrams::Invalid),
        ("?to=@monk&amount=99999999999", SendGrams::Invalid),
        ("?to=@", SendGrams::Invalid),
        ("?to=@bad-name", SendGrams::Invalid),
        ("?to=not%20an%20address", SendGrams::Invalid),
        ("?to=https://example.com", SendGrams::Invalid),
        ("?to=short", SendGrams::Invalid),
    ];
    for (query, expected) in cases {
        assert_eq!(web(&format!("sendgrams{query}")), gifts(expected.clone()), "{query}");
        assert_eq!(tg(&format!("sendgrams{query}")), gifts(expected), "{query}");
    }
}

#[test]
fn only_the_exact_send_grams_action_opens_the_wallet() {
    assert_eq!(web("SendGrams/"), gifts(SendGrams::Wallet));
    let start = "sendgrams?startapp=tonconnect-v__2-id__ca7fa7bada33f4040f13abd9d1bcbfa9404f23ae250df0bfbfb9a209bd421706-ret__back";
    assert_eq!(web(start), gifts(SendGrams::Wallet));
    let bot = Link::Resolved { name: "sendgramsbot".into(), post: None, opens_profile: false, action: None };
    assert_eq!(web("sendgramsbot"), Some(bot));
    assert_eq!(tg("sendgramsbot"), nothing());
}

#[test]
fn a_send_grams_link_needs_a_context() {
    assert_eq!(web_with("sendgrams?to=@monk", NONE), None);
    assert_eq!(scheme_link("tg://sendgrams?to=@monk", NONE), nothing());
}

fn wallpaper(link: Option<Link>) -> Wallpaper {
    match link {
        Some(Link::Wallpaper(value)) => value,
        other => panic!("{other:?}"),
    }
}

type Case = (&'static str, &'static [u32], Option<i32>, Option<i32>, bool);

#[test]
fn a_web_wallpaper_link_keeps_its_colors_and_settings() {
    let cases: [Case; 3] = [
        ("bg/ff0000~00ff00?rotation=45&intensity=20&mode=blur", &[0xffff0000, 0xff00ff00], Some(45), Some(20), true),
        ("bg/12345678~fEdCbA~invalid?rotation=315&mode=blur", &[0x78123456, 0xfffedcba], Some(315), Some(80), true),
        ("bg/abcdef0-123456?rotation=310&intensity=invalid", &[0xffabcdef, 0xff123456], None, None, false),
    ];
    for (path, colors, rotation, intensity, is_blurred) in cases {
        let expected =
            Wallpaper { slug: None, has_settings: true, colors: colors.to_vec(), is_blurred, intensity, rotation };
        assert_eq!(wallpaper(web(path)), expected, "{path}");
    }
}

#[test]
fn a_scheme_wallpaper_link_keeps_only_colors_and_rotation() {
    let cases: [(&str, &[u32], Option<i32>); 6] = [
        ("bg?bg_color=12345678~fEdCbA&rotation=45&mode=blur&intensity=20", &[0x78123456, 0xfffedcba], Some(45)),
        ("bg?bg_color=123456", &[0xff123456], None),
        ("bg?color=abcdef&bg_color=fedcba", &[0xffabcdef], None),
        ("bg?gradient=abcdef-123456&rotation=135", &[0xffabcdef, 0xff123456], Some(135)),
        ("bg?gradient=abcdef~123456~fedcba", &[0xffabcdef, 0xff123456, 0xfffedcba], None),
        ("bg?bg_color=123456&rotation=46", &[0xff123456], None),
    ];
    for (address, colors, rotation) in cases {
        let expected = Wallpaper {
            slug: None,
            has_settings: false,
            colors: colors.to_vec(),
            is_blurred: false,
            intensity: None,
            rotation,
        };
        assert_eq!(wallpaper(tg(address)), expected, "{address}");
    }
    assert_eq!(tg("bg?bg_color=111111-222222-333333"), nothing());
}

#[test]
fn a_wallpaper_slug_keeps_its_fallback_colors() {
    let long = "abcdefghijklmnopqrstuvwxyz_";
    let long_path = format!("bg/{long}?bg_color=012345-abcdef&intensity=-5");
    let colors = [0xff012345, 0xffabcdef];
    let cases: [(Option<Link>, &str, &[u32], i32); 4] = [
        (web(&long_path), long, &colors, -5),
        (web("bg/abcdef?bg_color=not-a-color"), "", &[], 80),
        (tg("bg?slug=pattern&bg_color=012345~abcdef&intensity=32"), "pattern", &colors, 32),
        (tg("bg?slug=pattern&bg_color=111111-222222-333333"), "pattern", &[], 80),
    ];
    for (link, slug, colors, intensity) in cases {
        let value = wallpaper(link);
        assert_eq!(value.slug.as_deref(), Some(slug));
        assert_eq!(value.colors, colors, "{slug}");
        assert_eq!(value.intensity, Some(intensity), "{slug}");
    }
    let value = wallpaper(tg("bg?slug=wallpaper&rotation=46"));
    assert_eq!((value.slug.as_deref(), value.rotation), (Some("wallpaper"), None));
}

#[test]
fn a_wallpaper_gradient_keeps_every_component_value() {
    let table: Vec<_> = (0..=255u32).map(|byte| format!("{byte:02x}{byte:02x}{byte:02x}{byte:02x}")).collect();
    let table = table.join("~");
    let expected: Vec<u32> = (0..=255).map(|byte| byte * 0x01010101).collect();
    assert_eq!(wallpaper(web(&format!("bg/{table}"))).colors, expected);
    assert_eq!(wallpaper(tg(&format!("bg?bg_color={table}"))).colors, expected);
}

fn bot(manager: &str, name: &str, title: Option<&str>) -> Option<Link> {
    Some(Link::CreateBot { manager: manager.into(), bot: name.into(), title: title.map(Into::into) })
}

#[test]
fn a_bot_creation_link_names_its_manager_bot_and_title() {
    let full = bot("OpenClawBot", "durgerkingbot", Some("Durger King"));
    assert_eq!(web("newbot/OpenClawBot/durgerkingbot?name=Durger+King"), full);
    assert_eq!(tg("newbot?manager=OpenClawBot&username=durgerkingbot&name=Durger%20King"), full);
    assert_eq!(web("newbot/OpenClawBot"), bot("OpenClawBot", "", None));
    assert_eq!(tg("newbot?manager=OpenClawBot"), bot("OpenClawBot", "", None));
    assert_eq!(web("newbot/OpenClawBot?name=Durger%20King"), bot("OpenClawBot", "", Some("Durger King")));
    assert_eq!(web("newbot/OpenClawBot?name=1%2B1"), bot("OpenClawBot", "", Some("1 1")));
    assert_eq!(web("newbot/OpenClawBot?title=Durger"), bot("OpenClawBot", "", None));
    assert_eq!(tg("newbot?manager=OpenClawBot&name=Durger+King"), bot("OpenClawBot", "", Some("Durger+King")));
}

#[test]
fn a_bot_creation_link_needs_a_manager_and_a_context() {
    assert_eq!(tg("newbot?username=durgerkingbot&name=Durger"), nothing());
    assert_eq!(tg("newbot?manager=&username=durgerkingbot"), nothing());
    for path in ["newbot/", "newbot"] {
        assert!(!matches!(web(path), Some(Link::CreateBot { .. })), "{path}");
    }
    assert_eq!(web_with("newbot/OpenClawBot", NONE), None);
    assert_eq!(scheme_link("tg://newbot?manager=OpenClawBot", NONE), nothing());
}

fn by_id(peer: i64, is_group: bool, message: Option<i32>, opens_chat: bool) -> Option<Link> {
    Some(Link::Peer { peer, is_group, message, opens_chat })
}

#[test]
fn a_link_by_id_names_a_user_or_a_group() {
    let cases = [
        ("user?id=42", by_id(42, false, None, false)),
        ("user?id=7000000001", by_id(7_000_000_001, false, None, false)),
        ("user/?id=42", by_id(42, false, None, false)),
        ("user?id=42#top", by_id(42, false, None, false)),
        ("user?id=4503599627370495", by_id(4_503_599_627_370_495, false, None, false)),
        ("openmessage?user_id=42", by_id(42, false, None, true)),
        ("openmessage?user_id=7000000001&message_id=15", by_id(7_000_000_001, false, Some(15), true)),
        ("openmessage?chat_id=4001", by_id(4001, true, None, true)),
        ("openmessage?message_id=9&chat_id=4001", by_id(4001, true, Some(9), true)),
        ("openmessage?user_id=42&message_id=2147483647", by_id(42, false, Some(i32::MAX), true)),
    ];
    for (address, expected) in cases {
        assert_eq!(tg(address), expected, "{address}");
    }
}

#[test]
fn a_malformed_link_by_id_does_nothing() {
    for address in [
        "user",
        "user?id=",
        "user?id=0",
        "user?id=-5",
        "user?id=+5",
        "user?id=abc",
        "user?id=4x",
        "user?id=4.2",
        "user?id=4503599627370496",
        "user?id=99999999999999999999999999",
        "user?id=٤٢",
        "user?user_id=42",
        "openmessage",
        "openmessage?user_id=0",
        "openmessage?user_id=-1",
        "openmessage?chat_id=abc",
        "openmessage?id=42",
        "openmessage?user_id=42&chat_id=4001",
        "openmessage?user_id=42&message_id=0",
        "openmessage?user_id=42&message_id=-3",
        "openmessage?user_id=42&message_id=abc",
        "openmessage?user_id=42&message_id=2147483648",
        "openmessage?chat_id=4503599627370496",
        "openmessage?channel_id=42",
        "openmessage?user_id=&message_id=4",
    ] {
        assert_eq!(tg(address), nothing(), "{address}");
    }
}

#[test]
fn a_link_by_id_does_not_capture_other_commands() {
    for name in ["username", "users", "openmessages", "user_id"] {
        let address = format!("{name}?id=42");
        assert_eq!(tg(&address), Some(Link::Named(Named::UnsupportedScheme, name.into())), "{address}");
    }
    assert_eq!(tg("settings"), Some(Link::Settings(telegram_link_parts::Settings::General)));
    assert!(matches!(tg("sendgrams?to=EQD&amount=1"), Some(Link::SendGrams(_))));
    let post = Link::Resolved { name: "_private_1234".into(), post: Some(7), opens_profile: false, action: None };
    assert_eq!(tg("privatepost?channel=1234&post=7"), Some(post));
}

#[test]
fn only_the_stake_path_opens_staking() {
    let staking = gifts(SendGrams::Staking);
    for path in ["sendgrams/stake", "SendGrams/Stake/", "sendgrams/stake#position"] {
        assert_eq!(web(path), staking, "{path}");
    }
    for address in ["sendgrams/stake", "sendgrams/stake/?to=@monk"] {
        assert_eq!(tg(address), staking, "{address}");
    }
    assert_ne!(web("sendgrams/staker"), staking);
    assert_ne!(tg("sendgrams/stake/more"), staking);
    assert_ne!(web("sendgrams?startapp=stake"), staking);
}

#[test]
fn an_appearance_link_opens_the_place_it_names() {
    use telegram_link_parts::Settings::*;
    for (path, destination) in [
        ("stickers-and-emoji/trending", Page("stickers.featured", None)),
        ("stickers-and-emoji/archived", Page("stickers.archived", None)),
        ("stickers-and-emoji/archived/edit", Page("stickers.archived", None)),
        ("stickers-and-emoji/suggest-by-emoji", Page("stickers.installed", Some("suggest"))),
        ("stickers-and-emoji/dynamic-order", Page("stickers.installed", Some("dynamicPackOrder"))),
        ("stickers-and-emoji/emoji/quick-reaction", Page("stickers.installed", Some("quickReaction"))),
        ("stickers-and-emoji/emoji/quick-reaction/choose", Page("stickers.installed", Some("quickReaction"))),
        ("stickers-and-emoji/large-emoji", Page("settings.general", Some("bigEmoji"))),
        ("your-color/name/use-gift", Page("settings.appearance", Some("name_color"))),
        ("night-mode", Page("settings.appearance", Some("theme_night_mode"))),
        ("auto-night-mode", Page("settings.autonight", None)),
        ("app-icon", Page("settings.appearance", Some("dock_icon"))),
    ] {
        assert_eq!(tg(&format!("settings/appearance/{path}")), Some(Link::Settings(destination)), "{path}");
    }
}

#[test]
fn settings_paths_only_select_known_destinations() {
    use telegram_link_parts::Settings::*;
    for (path, destination) in [
        ("notifications/private-chats/new", Category { name: "privateChats", focus: "", stories: false }),
        ("notifications/groups/show-sender", Category { name: "groupChats", focus: "", stories: false }),
        ("notifications/channels/important", Category { name: "channels", focus: "", stories: false }),
        ("notifications/stories/show", Category { name: "stories", focus: "", stories: true }),
        ("notifications/stories/preview", Category { name: "stories", focus: "", stories: true }),
        ("notifications/stories/important", Category { name: "stories", focus: "important", stories: true }),
        ("notifications/stories/new", Category { name: "stories", focus: "enabled", stories: true }),
        ("notifications/groups/show", Category { name: "groupChats", focus: "enabled", stories: false }),
        ("notifications/groups/delete-exceptions", Category { name: "groupChats", focus: "deleteAll", stories: false }),
        ("notifications/reactions/stories", Page("settings.reactionnotifications", Some(""))),
        ("notifications/reactions/show-sender", Page("settings.reactionnotifications", Some("showSender"))),
        ("notifications/reactions/sound", Page("settings.reactionnotifications", Some("sound"))),
        ("notifications/reactions/secret", Page("settings.reactionnotifications", Some(""))),
        ("devices//auto-terminate/ignored", Page("settings.sessions", Some("ttl"))),
        ("devices/terminate-sessions-extra", Devices),
        ("devices/\u{301}terminate-sessions", General),
        ("privacy/auto-delete/delete-all", AutoDelete),
        ("privacy/auto-delete/unknown", AutoDelete),
        ("privacy//2sv/reset", TwoStep),
        ("privacy/two-step", TwoStep),
        ("password", Password),
        ("privacy/passcode", Passcode),
        ("privacy/email", LoginEmail),
        ("privacy/login-email", LoginEmail),
        ("login_email", LoginEmail),
        ("devices/terminate-sessions", TerminateSessions),
        ("change_number", ChangeNumber),
        ("edit-profile/change-number", ChangeNumber),
        ("enable_log", EnableLog),
        ("privacy/calls", SelectivePrivacy("voiceCalls")),
        ("privacy/p2p", SelectivePrivacy("voiceCalls")),
        ("privacy/Phone", Privacy),
        ("settings.sessions", General),
        ("terminateSessions", General),
        ("page/settings.sessions", General),
        ("", General),
        ("/", General),
        ("themes", Page("settings.appearance", None)),
        ("devices", Devices),
        ("devices/auto-terminate", Page("settings.sessions", Some("ttl"))),
        ("folders", Folders),
        ("folders/new", NewFolder),
        ("folders/edit", Folders),
        ("folders/create", NewFolder),
        ("privacy", Privacy),
        ("privacy/phone", SelectivePrivacy("phoneNumber")),
        ("privacy/phone-number", SelectivePrivacy("phoneNumber")),
        ("privacy/forwards", SelectivePrivacy("forwards")),
        ("privacy/profile-photos", SelectivePrivacy("profilePhoto")),
        ("privacy/bio", SelectivePrivacy("bio")),
        ("privacy/birthday", SelectivePrivacy("birthday")),
        ("privacy/gifts", SelectivePrivacy("gifts")),
        ("privacy/blocked", Page("settings.blocked", None)),
        ("privacy/auto-delete", AutoDelete),
        ("privacy/data-settings", Page("sessions.websites", None)),
        ("privacy/active-websites", Page("sessions.websites", None)),
        ("privacy/saved-music", SelectivePrivacy("savedMusic")),
        ("privacy/last-seen", SelectivePrivacy("presence")),
        ("privacy/last-seen/never", SelectivePrivacy("presence")),
        ("privacy/voice/always", SelectivePrivacy("voiceMessages")),
        ("privacy/invites", SelectivePrivacy("groupInvitations")),
        ("privacy/2sv/change-email", TwoStep),
        ("privacy/unknown", Privacy),
        ("phone_privacy", SelectivePrivacy("phoneNumber")),
        ("auto_delete", AutoDelete),
        ("send-gift", SendGift { stars: false }),
        ("send-gift/self", GiftToSelf),
        ("ask-question", AskQuestion),
        ("faq", Faq),
        ("privacy-policy", PrivacyPolicy),
        ("search", Search),
        ("business", Business("")),
        ("business/do-not-hide-ads", Business("toggle_ads")),
        ("stars", Stars { ton: false, top_up: false }),
        ("stars/top-up", Stars { ton: false, top_up: true }),
        ("stars/stats", StarStats),
        ("stars/gift", SendGift { stars: true }),
        ("stars/earn", EarnStars),
        ("premium", Premium),
        ("language", Page("settings.language", None)),
        ("language/do-not-translate", Page("settings.language", Some("doNotTranslate"))),
        ("translation", Page("settings.language", Some(""))),
        ("translation/do-not-translate", Page("settings.language", Some("doNotTranslate"))),
        ("ton", Stars { ton: true, top_up: false }),
        ("appearance", Page("settings.appearance", None)),
        ("appearance/text-size", Page("settings.appearance", Some("theme_text_size"))),
        ("appearance/wallpapers", Wallpapers),
        ("appearance/themes", Page("settings.appearance", Some("theme_list"))),
        ("appearance/color-theme", Page("settings.appearance", Some("theme_accent_list"))),
        ("appearance/stickers-and-emoji", Page("stickers.installed", None)),
        ("appearance/stickers-and-emoji/emoji", Page("stickers.installed", None)),
        ("data", Page("settings.data_storage", None)),
        ("data/storage", Page("storage.usage", None)),
        ("data/network", Page("settings.network_usage", None)),
        ("data/usage", Page("settings.network_usage", None)),
        ("data/auto-download", Page("settings.data_storage", Some("reset"))),
        ("data/proxy", Proxy),
        ("data/proxy/add", AddProxy),
        ("data/proxy/add-proxy", AddProxy),
        ("notifications", Page("settings.notifications", Some(""))),
        ("notifications/include-channels", Page("settings.notifications", Some("includeChannels"))),
        ("notifications/include-muted-chats", Page("settings.notifications", Some("includeMutedChats"))),
        ("notifications/count-unread-messages", Page("settings.notifications", Some("unreadCountCategory"))),
        ("notifications/sound", Page("settings.notifications", Some("tone"))),
        ("notifications/message-effect", Page("settings.notifications", Some("messageEffect"))),
        ("notifications/badge", Page("settings.notifications", Some("badgeEnabled"))),
        ("notifications/show", Page("settings.notifications", Some("messagePreviews"))),
        ("notifications/accounts", Page("settings.notifications", Some("allAccounts"))),
        ("notifications/new-contacts", Page("settings.notifications", Some("joinedNotifications"))),
        ("notifications/reset", Page("settings.notifications", Some("reset"))),
        ("notifications/groups/sound", Category { name: "groupChats", focus: "sound", stories: false }),
        (
            "notifications/private-chats/add-exception",
            Category { name: "privateChats", focus: "addException", stories: false },
        ),
        ("notifications/channels/preview", Category { name: "channels", focus: "previews", stories: false }),
        ("notifications/stories/show-sender", Category { name: "stories", focus: "previews", stories: true }),
        ("notifications/reactions", Page("settings.reactionnotifications", Some(""))),
        ("notifications/reactions/messages", Page("settings.reactionnotifications", Some("messages"))),
        ("calls", Calls),
        ("calls/start-call", StartCall),
        ("edit-profile", EditProfile("")),
        ("edit_profile", EditProfile("")),
        ("edit/username", EditProfile("username")),
        ("edit/change-number", ChangeNumber),
        ("change-number", ChangeNumber),
        ("my-stories", MyStories),
        ("my-profile", MyProfile),
        ("qr-code", QrCode),
        ("power-saving", Page("settings.litemode", None)),
        ("chat", Chat),
        ("profile-color/name/use-gift", EditProfile("")),
        ("profile-photo/use-emoji", EditProfile("")),
        ("emoji-status", General),
        ("unknown", General),
        ("unknown/page", General),
        ("devices?source=site", Devices),
    ] {
        let address = format!("settings/{path}");
        assert_eq!(tg(&address), Some(Link::Settings(destination)), "{path}");
        assert_eq!(scheme_link(&format!("tg://{address}"), NONE), Some(Link::Nothing), "{path}");
    }
    assert_eq!(tg("settings?source=site"), Some(Link::Settings(General)));
    assert_eq!(scheme_link("tg://settings?source=site", NONE), Some(Link::Nothing));
    assert_eq!(tg("settingsunknown"), nothing());
}

#[test]
fn a_top_up_link_needs_only_an_amount() {
    for address in ["stars_topup?balance=100", "stars_topup?balance=100&purpose="] {
        assert_eq!(tg(address), Some(Link::TopUp { amount: 100, purpose: String::new() }), "{address}");
    }
}

#[test]
fn a_privacy_link_opens_the_row_it_names() {
    use telegram_link_parts::Settings::*;
    for (path, row) in [
        ("messages", "messages"),
        ("messages/set-price", "messages"),
        ("passkey", "passkeys"),
        ("passkey/create", "passkeys"),
        ("self-destruct", "accountTimeout"),
        ("archive-and-mute", "archiveAndMute"),
        ("data-settings/suggest-contacts", "topPeers"),
        ("data-settings/delete-cloud-drafts", "cloudDraft"),
        ("data-settings/clear-payment-info", "clearPayments"),
        ("data-settings/link-previews", "secretPreview"),
    ] {
        let destination = Page("settings.privacy", Some(row));
        assert_eq!(tg(&format!("settings/privacy/{path}")), Some(Link::Settings(destination)), "{path}");
    }
    for path in ["data-settings", "data-settings/bot-settings"] {
        let websites = Link::Settings(Page("sessions.websites", None));
        assert_eq!(tg(&format!("settings/privacy/{path}")), Some(websites), "{path}");
    }
}

#[test]
fn slug_aliases_and_fallbacks() {
    let routes = [
        ("addtheme", "addtheme", true, Named::Theme),
        ("invoice", "invoice", true, Named::Invoice),
        ("addlist", "addlist", true, Named::Folder),
        ("giftcode", "giftcode", false, Named::Gift),
        ("message", "m", false, Named::BusinessLink),
        ("nft", "nft", false, Named::Nft),
        ("call", "call", false, Named::JoinCall),
        ("stargift_auction", "auction", false, Named::Auction),
        ("addstyle", "addstyle", false, Named::AddStyle),
    ];
    for (command, path, external, route) in routes {
        for suffix in ["", "Extra", "/path", "#part"] {
            let address = format!("{command}{suffix}?slug=AbC");
            assert_eq!(tg(&address), Some(Link::Named(route, "AbC".into())), "{address}");
            assert_eq!(scheme_link(&format!("tg://{address}"), NONE), nothing(), "{address}");
            assert_eq!(tg(&format!("{command}{suffix}")), nothing(), "{command}{suffix}");
        }
        for domain in ["t.me", "telegram.me", "telegram.dog"] {
            for (slug, query) in [("", ""), ("AbC", ""), ("a%2Fb", "?x=1"), ("AbC", "?from=a/b?c#d"), ("AbC", "#top")] {
                let tail = format!("{path}/{slug}{query}");
                let url = format!("https://{domain}/{tail}");
                let start = url.len() - tail.len();
                assert_eq!(web_link(&url, start, ALL), Some(Link::Named(route, slug.into())), "{url}");
                let fallback = external.then_some(Link::External { confirms: false });
                assert_eq!(web_link(&url, start, NONE), fallback, "{url}");
            }
            let tail = format!("{path}/abc/42");
            let extra = format!("https://{domain}/{tail}");
            let expected = if external {
                Link::External { confirms: false }
            } else {
                Link::Resolved { name: path.into(), post: Some(42), opens_profile: false, action: None }
            };
            assert_eq!(web_link(&extra, extra.len() - tail.len(), ALL), Some(expected), "{extra}");
        }
    }
}

#[test]
fn a_profile_link_opens_the_row_it_names() {
    use telegram_link_parts::Settings::*;
    for page in ["edit", "edit-profile", "edit_profile"] {
        for (item, row) in [
            ("bio", "about"),
            ("birthday", "birthday"),
            ("your-color", "name_color"),
            ("channel", "personal_channel"),
            ("add-account", "add_account"),
            ("log-out", "logout"),
            ("first-name", ""),
        ] {
            let path = format!("settings/{page}/{item}");
            assert_eq!(tg(&path), Some(Link::Settings(EditProfile(row))), "{path}");
        }
    }
    let translation = Page("settings.language", Some("translateChats"));
    assert_eq!(tg("settings/language/translate-chats"), Some(Link::Settings(translation)));
}

#[test]
fn the_ton_page_has_both_names_in_settings_links() {
    use telegram_link_parts::Settings::Stars;
    for address in ["settings/ton", "settings/grams"] {
        assert_eq!(tg(address), Some(Link::Settings(Stars { ton: true, top_up: false })), "{address}");
    }
}

#[test]
fn scheme_boundaries() {
    for command in
        ["companion", "agent", "dictator", "user", "openmessage", "socks", "proxy", "webproxy", "confirmphone"]
    {
        for suffix in ["name", "_", "42"] {
            let path = format!("{command}{suffix}");
            let address = format!("{path}?id=1");
            assert_eq!(tg(&address), Some(Link::Named(Named::UnsupportedScheme, path)), "{address}");
            assert_eq!(scheme_link(&format!("tg://{address}"), NONE), None, "{address}");
        }
    }
    for suffix in ["", "/", "?arg", "#part", "extra"] {
        let sep = if suffix == "?arg" { "&" } else { "?" };
        let login = format!("login{suffix}{sep}code=0012");
        assert_eq!(
            scheme_link(&format!("tg://{login}"), NONE),
            Some(Link::Named(Named::LoginCode, "0012".into())),
            "{login}"
        );
        for command in ["stars", "ton", "grams"] {
            let address = format!("{command}{suffix}");
            assert_eq!(tg(&address), Some(Link::Stars { is_ton: command != "stars" }), "{address}");
            assert_eq!(scheme_link(&format!("tg://{address}"), NONE), nothing(), "{address}");
        }
    }
    assert_eq!(tg("stars_topup"), nothing());
    assert_eq!(tg("stars_topup?balance=5&purpose=x"), Some(Link::TopUp { amount: 5, purpose: "x".into() }));
    for (command, has_secret) in [("proxy", true), ("socks", false)] {
        let address = format!("tg://{command}?bad=1");
        assert_eq!(tg(&format!("{command}?bad=1")), Some(Link::Proxy { address, has_secret }), "{command}");
    }
    for command in
        ["webproxy", "confirmphone", "passport", "sendgramsExtra", "newbot", "oauth", "resolve", "privatepost"]
    {
        assert_eq!(tg(&format!("{command}?bad=1")), nothing(), "{command}");
    }
}
