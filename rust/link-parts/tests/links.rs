use telegram_link_parts::{Action, Link, Named, Options, Query, SendGrams, scheme_link, web_link};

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
