use telegram_link_parts::{Action, Link, Named, Options, Query, SendGrams, outside_address, scheme_link, web_link};

const ALL: Options = Options { has_context: true, has_open_info: true, has_source: false };

fn web(path: &str) -> Option<Link> {
    let whole = format!("https://t.me/{path}");
    web_link(&whole, whole.len() - path.len(), ALL)
}

fn chat(name: &str, post: Option<i32>, action: Option<Action>) -> Option<Link> {
    Some(Link::Resolved { name: name.into(), post, opens_profile: false, action })
}

#[test]
fn a_web_link_names_its_target() {
    let webapp = Action::WebApp { app: "app".into(), command: Some("a b".into()) };
    for (path, link) in [
        ("durov/12", chat("durov", Some(12), None)),
        ("durov/12?t=1m5s", chat("durov", Some(12), Some(Action::OpenMedia(65)))),
        ("durov/app?StartApp=a%20b", chat("durov", None, Some(webapp))),
        ("durov/5/12", Some(Link::Topic { name: "durov".into(), thread: 5, comment: Some(12) })),
        ("nft/Star-1", Some(Link::Named(Named::Nft, "Star-1".into()))),
        ("sendgrams/stake", Some(Link::SendGrams(SendGrams::Staking))),
    ] {
        assert_eq!(web(path), link, "{path}");
    }
}

#[test]
fn message_links_seek_to_mixed_case_timecodes_and_implicit_seconds() {
    for (time, seconds) in [("1m30", 90), ("1M30S", 90), ("1H2m3", 3723), ("1h5", 3605), ("10:23", 623)] {
        let public = chat("alice", Some(42), Some(Action::OpenMedia(seconds)));
        let private = chat("_private_123", Some(42), Some(Action::OpenMedia(seconds)));
        assert_eq!(web(&format!("alice/42?t={time}")), public);
        assert_eq!(web(&format!("c/123/42?t={time}")), private);
        assert_eq!(scheme_link(&format!("tg://resolve?domain=alice&post=42&t={time}"), ALL), public);
        assert_eq!(scheme_link(&format!("tg://privatepost?channel=123&post=42&t={time}"), ALL), private);
    }
    for time in ["1m30x", "1s2", "1m-5", "596523H14m8", "1:234"] {
        assert_eq!(web(&format!("alice/42?t={time}")), chat("alice", Some(42), None), "{time}");
    }
}

#[test]
fn a_topic_link_keeps_the_requested_comment() {
    for name in ["alice", "book_club", "news2026"] {
        for (thread, comment) in [(5, 7), (42, 123), (1000, 12345)] {
            for query in [format!("topic={thread}&comment={comment}"), format!("comment={comment}&topic={thread}")] {
                let expected = Some(Link::Comments { name: name.into(), thread, comment: Some(comment) });
                assert_eq!(scheme_link(&format!("tg://resolve?domain={name}&{query}"), ALL), expected);
                assert_eq!(web(&format!("{name}?{query}")), expected);
            }
            let topic = Some(Link::Topic { name: name.into(), thread, comment: None });
            assert_eq!(web(&format!("{name}?topic={thread}")), topic);
            assert_eq!(web(&format!("{name}?topic={thread}&comment=")), topic);
        }
    }
}

#[test]
fn an_encoded_plus_opens_the_invitation_or_the_phone_number() {
    let invitation = Some(Link::Named(Named::JoinChat, "AbC-d_12".into()));
    for plus in ["+", "%2B", "%2b"] {
        for end in ["", "/", "?utm_source=qr", "#top"] {
            assert_eq!(web(&format!("{plus}AbC-d_12{end}")), invitation, "{plus} {end}");
            assert_eq!(web(&format!("{plus}12025550123{end}")), chat("12025550123", None, None), "{plus} {end}");
        }
        let draft = Some(Action::Draft("Hi".into()));
        assert_eq!(web(&format!("{plus}12025550123?text=Hi")), chat("12025550123", None, draft), "{plus}");
    }
    assert_eq!(web("%20AbC-d_12"), invitation);
    assert_eq!(web("%2DAbC"), chat("%2DAbC", None, None));
}

#[test]
fn a_scheme_link_names_its_target() {
    for (address, link) in [
        ("tg://addemoji?set=Cats", Some(Link::Stickers { set: "Cats".into(), is_emoji: true })),
        ("tg://user?id=42", Some(Link::Peer { peer: 42, is_group: false, message: None, opens_chat: false })),
        ("tg://resolve?domain=durov&post=7", chat("durov", Some(7), None)),
        ("tg://ton", Some(Link::Stars { is_ton: true })),
    ] {
        assert_eq!(scheme_link(address, ALL), link, "{address}");
    }
}

#[test]
fn a_query_keeps_broken_percent_codes() {
    let query = Query::read("a?B=%zz+%20&c&d=%D0%BF+x", true);
    let pair = |name: &str, value: &str| (name.to_owned(), value.to_owned());
    assert_eq!(query.values, [pair("b", "%zz %20"), pair("d", "п x")]);
    assert_eq!(query.flags, ["c"]);
}

#[test]
fn a_plain_percent_sign_leaves_the_text_readable() {
    let value = "Hello!%20Is%20the%2020%%20discount%20still%20valid?";
    let text = "Hello! Is the 20% discount still valid?";
    let draft = |text: &str| chat("durov", None, Some(Action::Draft(text.into())));
    assert_eq!(web(&format!("durov?text={value}")), draft(text));
    assert_eq!(scheme_link(&format!("tg://resolve?domain=durov&text={value}"), ALL), draft(text));
    let encoded = "Save%2020%25%20at%20https%3A%2F%2Fa.example%2Fred%2520shoes";
    assert_eq!(web(&format!("durov?text={encoded}")), draft("Save 20% at https://a.example/red%20shoes"));
    let share = Some(Link::Share { url: "https://a.example/-50%".into(), text: Some(text.into()) });
    assert_eq!(web(&format!("share/url?url=https%3A%2F%2Fa.example%2F-50%&text={value}")), share);
    assert_eq!(scheme_link(&format!("tg://msg_url?url=https://a.example/-50%&text={value}"), ALL), share);
    for (value, text) in [
        ("10%%20%D0%BD%D0%B0", "10% на"),
        ("100%25%20%", "100% %"),
        ("(%)%21", "(%)!"),
        ("%é%20", "%é "),
        ("%FF%20%", "%FF%20%"),
    ] {
        assert_eq!(Query::read(&format!("a?b={value}"), false).values, [("b".into(), text.into())], "{value}");
    }
}

#[test]
fn a_plus_in_the_text_for_a_chat_is_a_space() {
    for (value, text) in [
        ("Hello+world", "Hello world"),
        ("%D0%9A%D0%B0%D0%BA+%D0%B4%D0%B5%D0%BB%D0%B0%3F", "Как дела?"),
        ("C%2B%2B+course%20today", "C++ course today"),
        ("2%2B2", "2+2"),
        ("20%+off", "20% off"),
        ("%40bot+hi", " @bot hi"),
    ] {
        let draft = |name: &str| chat(name, None, Some(Action::Draft(text.into())));
        assert_eq!(web(&format!("durov?text={value}")), draft("durov"), "{value}");
        assert_eq!(web(&format!("+12025550123?Text={value}")), draft("12025550123"), "{value}");
        assert_eq!(scheme_link(&format!("tg://resolve?domain=durov&text={value}"), ALL), draft("durov"), "{value}");
        assert_eq!(scheme_link(&format!("tg://resolve?phone=12025550123&text={value}"), ALL), draft("12025550123"));
    }
    let attach = Action::AttachBot { bot: "durov".into(), start: None, choices: Some("users+bots".into()) };
    assert_eq!(web("durov?startattach&choose=users+bots"), chat("durov", None, Some(attach)));
    let invite = Link::InviteBot {
        name: "durov".into(),
        start: None,
        rights: Some("post_messages+edit_messages".into()),
        is_channel: true,
    };
    assert_eq!(web("durov?startchannel&admin=post_messages+edit_messages"), Some(invite));
}

#[test]
fn an_email_address_opens_as_a_letter() {
    for email in
        ["mail@example.com", "First.Last+tag@sub.example-domain.com", "A-Z0-9._%+-@example.io", "alice@example.org"]
    {
        assert_eq!(outside_address(email), format!("mailto:{email}"));
        assert_eq!(outside_address(&format!("\u{2028} {email}\r\n")), format!("mailto:{email}"));
    }
    let longest_zone = "z".repeat(64);
    assert_eq!(outside_address(&format!("a@b.{longest_zone}")), format!("mailto:a@b.{longest_zone}"));
    for other in [
        "",
        "example.com",
        "mail@",
        "@example.com",
        "x mail@example.com",
        "mail@example.com x",
        "mail@example.com,",
        "mail@example",
        "mail@.com",
        "mail@example.c",
        "mail@example.c0m",
        "mail@two@example.com",
        "user:word@example.com",
        "mail@example.com/path",
        "mail@example.com#part",
        "büro@example.com",
        &format!("a@b.{longest_zone}z"),
    ] {
        assert_eq!(outside_address(other), format!("http://{other}"));
    }
}

#[test]
fn an_address_without_a_known_scheme_opens_as_a_site() {
    for site in [
        "example.org/path",
        "httpbin.org/get",
        "ftp.gnu.org/pub",
        "example.org/?next=https://a.org",
        "//example.org",
        "eleven.char://a",
    ] {
        assert_eq!(outside_address(site), format!("http://{site}"));
    }
    for address in [
        "https://example.org/path",
        "ftp://example.org/file",
        "https:/example.org/path",
        "https:example.org/path",
        "HTTPS:/example.org/path",
        "HTTP:example.org/path",
        "FTP:example.org/file",
        "chat://example.org/path",
        "elevenchars://example.org/path",
        "mytonwallet-tc://?v=2&id=1",
        "a://b/🎵🎵🎵",
        "ten.chars_://a",
        "ΩΩΩΩΩΩΩΩΩΩ://a",
        "mailto:alice@example.org",
        "MAILTO:alice@example.org",
        "http://[invalid",
    ] {
        assert_eq!(outside_address(address), address);
    }
}

#[test]
fn only_the_first_fragment_mark_of_an_address_stays() {
    for count in [1, 2, 100_000] {
        let link = format!("https://example.org/{}", "#".repeat(count));
        assert_eq!(outside_address(&link), format!("https://example.org/#{}", "%23".repeat(count - 1)));
    }
    assert_eq!(outside_address("https://example.org/path#one#two#three"), "https://example.org/path#one%23two%23three");
    assert_eq!(outside_address("example.org#one"), "http://example.org#one");
    let spaces = " ".repeat(1_000_000);
    assert_eq!(outside_address(&format!("{spaces}example.org{spaces}")), "http://example.org");
}

#[test]
fn a_phone_number_written_with_the_newest_decimal_digits_is_still_a_phone_number() {
    for zero in [0x660, 0x10d30, 0x10d40, 0x116d0, 0x116da, 0x11bf0, 0x16130, 0x16d70, 0x1ccf0, 0x1e5f1] {
        let phone: String = (0..10).filter_map(|digit| char::from_u32(zero + digit)).collect();
        assert_eq!(phone.chars().count(), 10);
        assert_eq!(web(&format!("+{phone}")), chat(&phone, None, None), "U+{zero:X}");
    }
}
