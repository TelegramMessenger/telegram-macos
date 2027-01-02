use telegram_script_arguments::{
    Kind, Parameter, Value, chat_cursor, day_date, media_id, message_id, message_link, peer_id,
    valid, without_hidden,
};

fn number(kind: Kind, value: i64) -> bool {
    valid(&Value::Int(value), kind)
}

fn text(kind: Kind, value: &str) -> bool {
    valid(&Value::Text(value), kind)
}

#[test]
fn every_range_has_its_two_ends() {
    for (kind, first, last) in [
        (Kind::Count, 1, 200),
        (Kind::StarsCount, 1, 50),
        (Kind::TopWordsLimit, 1, 50),
        (Kind::Offset, 0, 100_000),
        (Kind::TzOffset, -43_200, 50_400),
        (Kind::AnalyticsMaxMessages, 1, 5_000),
        (Kind::ContextWindow, 0, 50),
        (Kind::ThreadDepth, 1, 8),
        (Kind::Int32, -2_147_483_648, 2_147_483_647),
        (Kind::ScheduleTimestamp, 1, 2_147_483_647),
        (Kind::MuteDuration, 60, 31_536_000),
    ] {
        assert!(number(kind, first) && number(kind, last), "{kind:?}");
        assert!(!number(kind, first - 1) || kind == Kind::MuteDuration && first - 1 == 0, "{kind:?}");
        assert!(!number(kind, last + 1), "{kind:?}");
    }
    assert!(number(Kind::MuteDuration, 0) && !number(Kind::MuteDuration, 1) && !number(Kind::MuteDuration, 59));
}

#[test]
fn every_text_has_its_longest_length() {
    for (kind, longest) in [
        (Kind::String, 1024),
        (Kind::WriteText, 4096),
        (Kind::DraftText, 4096),
        (Kind::PollQuestion, 255),
        (Kind::Cursor, 128),
        (Kind::PackName, 64),
        (Kind::ReactionKey, 64),
    ] {
        assert!(text(kind, &"a".repeat(longest)), "{kind:?}");
        assert!(!text(kind, &"a".repeat(longest + 1)), "{kind:?}");
    }
    for kind in [Kind::WriteText, Kind::PollQuestion, Kind::ReactionKey] {
        assert!(!text(kind, " \u{200B}\n") && !text(kind, ""), "{kind:?}");
    }
    assert!(!text(Kind::String, "a\0") && !text(Kind::Cursor, "a b"));
}

#[test]
fn every_list_has_its_most_items() {
    let list = |kind, item: &str, count| valid(&Value::List(vec![Value::Text(item); count]), kind);
    for (kind, item) in [
        (Kind::Strings, "a"),
        (Kind::Int64s, "1"),
        (Kind::PeerIds, "peer:0:1"),
        (Kind::MessageIds, "message:0:1:0:1"),
        (Kind::NonemptyMessageIds, "message:0:1:0:1"),
    ] {
        assert!(list(kind, item, 200) && !list(kind, item, 201), "{kind:?}");
    }
    assert!(list(Kind::MessageIds, "", 0) && !list(Kind::NonemptyMessageIds, "", 0));
    assert!(!list(Kind::PollOptions, "a", 1) && list(Kind::PollOptions, "a", 2));
    assert!(list(Kind::PollOptions, "a", 10) && !list(Kind::PollOptions, "a", 11));
    assert!(list(Kind::PollOptions, &"a".repeat(100), 2) && !list(Kind::PollOptions, &"a".repeat(101), 2));
}

#[test]
fn ids_stop_at_their_bounds() {
    assert!(peer_id("peer:2:72057594037927935").is_some() && peer_id("peer:2:72057594037927936").is_none());
    assert!(peer_id("peer:3:1").is_none() && peer_id("peer:0:0").is_none() && peer_id("peer:0:01").is_none());
    assert!(message_id("message:0:1:10:2147483647").is_some());
    for refused in ["message:0:1:2:1", "message:0:1:11:1", "message:0:1:0:0", "message:0:1:0:2147483648"] {
        assert!(message_id(refused).is_none(), "{refused}");
    }
    assert!(media_id("media:0:-1").is_some() && media_id("media:15:1").is_some());
    for refused in ["media:9:1", "media:10:1", "media:16:1", "media:0:0", "media:-1:1", "media:0:+1"] {
        assert!(media_id(refused).is_none(), "{refused}");
    }
    assert!(chat_cursor("c:0:1:10000:0:1:1").is_some() && chat_cursor("c:0:1:10001:0:1:1").is_none());
    assert!(chat_cursor("c:0:1:-1:0:1:1").is_some() && chat_cursor("c:0:1:-2:0:1:1").is_none());
    assert!(text(Kind::Int64, "-9223372036854775808") && !text(Kind::Int64, "9223372036854775808"));
}

#[test]
fn days_follow_the_calendar() {
    for day in ["1970-01-01", "2000-02-29", "2024-02-29", "2099-12-31", "2026-04-30"] {
        assert!(day_date(day).is_some(), "{day}");
    }
    for day in ["1969-12-31", "2100-01-01", "2023-02-29", "2026-04-31", "2026-13-01", "2026-00-01", "2026-01-00"] {
        assert!(day_date(day).is_none(), "{day}");
    }
}

#[test]
fn day_dates_require_ascii_digits() {
    for day in ["2026-+1-01", "2026-01-+1", "2026-+1-+2", "2026- 1-01", "2026-01- 1", "+999-01-01"] {
        assert!(day_date(day).is_none(), "{day}");
    }
}

#[test]
fn message_links_ignore_fragments() {
    for link in ["https://t.me/telegram/123", "t.me/c/42/7/9", "telegram.me/abc/1?single"] {
        let expected = message_link(link).unwrap();
        for fragment in ["#", "#section/2?x", "#📌مرحبا", "#e\u{301}"] {
            assert_eq!(message_link(&format!("{link}{fragment}")), Some(expected));
        }
    }
    assert!(message_link("t.me/abc/#1").is_none());
    assert!(message_link("t.me/abc/2147483648#note").is_none());
}

#[test]
fn every_address_of_telegram_opens_a_message_link() {
    let expected = message_link("https://t.me/telegram/123").unwrap();
    for host in ["t.me", "telegram.me", "telegram.dog", "T.ME", "Telegram.Dog", "www.t.me"] {
        for scheme in ["https://", "http://", ""] {
            assert_eq!(message_link(&format!("{scheme}{host}/telegram/123")), Some(expected), "{scheme}{host}");
        }
    }
    let channel = message_link("t.me/c/42/7/9").unwrap();
    assert_eq!(message_link("telegram.dog/c/42/7/9"), Some(channel));
    assert!(message_link("telegram.dogs/telegram/123").is_none());
    assert!(message_link("xtelegram.dog/telegram/123").is_none());
}

#[test]
fn links_have_their_bounds() {
    let user = |name: &str| message_link(&format!("t.me/{name}/1")).is_some();
    assert!(!user("ab") && user("abc") && user(&"a".repeat(64)) && !user(&"a".repeat(65)));
    let longest = format!("t.me/abc/1?{}", "x".repeat(245));
    assert!(message_link(&longest).is_some() && message_link(&(longest + "x")).is_none());
    assert!(message_link("t.me/abc/2147483647").is_some() && message_link("t.me/abc/2147483648").is_none());
    assert!(message_link("t.me/c/9223372036854775807/1").is_some() && message_link("t.me/c/0/1").is_none());
    assert!(message_link("t.me/abc/1?\u{301}x").is_none());
    assert!(message_link("t.me/abc/\u{301}1").is_none());
    assert!(message_link("https://\u{301}t.me/abc/1").is_none());
    assert!(message_link("t.me/abc/1?single").is_some());
    assert!(text(Kind::ReactionKey, "custom:\u{301}1"));
    assert!(text(Kind::ReactionKey, "custom:\u{200D}1"));
    assert!(!text(Kind::ReactionKey, "custom:abc"));
    assert!(text(Kind::ReactionKey, "custom:123"));
}

#[test]
fn message_links_check_fragment_grapheme_boundaries() {
    let expected = message_link("t.me/abc/1").unwrap();
    for refused in ["t.me/abc/1#\u{301}x", "t.me/abc/1#\u{301}", "t.me/abc/1#\u{200D}x", "t.me/abc/1#\u{301}x#note", "t.me/abc/1/2#\u{301}"] {
        assert!(message_link(refused).is_none(), "{refused:?}");
    }
    assert_eq!(message_link("t.me/abc/1#note#\u{301}"), Some(expected));
    assert_eq!(message_link("t.me/abc/1?a#\u{301}x"), Some(expected));
}

#[test]
fn without_hidden_rejects_invalid_list_elements() {
    let never = |_: _| false;
    for (kind, good) in [
        (Kind::PeerIds, "peer:0:1"),
        (Kind::MessageIds, "message:0:1:0:1"),
        (Kind::NonemptyMessageIds, "message:0:1:0:1"),
    ] {
        let parameters = [Parameter { kind, omittable: false, nullable: false }];
        assert!(without_hidden(&parameters, &[Value::List(vec![Value::Text(good), Value::Text("INVALID")])], &never).is_none());
        assert!(without_hidden(&parameters, &[Value::List(vec![Value::Text(good), Value::Int(42)])], &never).is_none());
        assert!(without_hidden(&parameters, &[Value::List(vec![Value::Text("INVALID")])], &never).is_none());
        assert!(without_hidden(&parameters, &[Value::List(vec![Value::Text(good)])], &never).is_some());
    }
}
