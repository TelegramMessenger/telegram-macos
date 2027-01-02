use loom_mini_app_rules::json::{Json, Number};
use loom_mini_app_rules::{json, reply, rules};

fn payload(text: &str) -> Option<json::Json> {
    json::object(text.as_bytes())
}

fn obj(pairs: Vec<(&str, Json)>) -> Json {
    Json::Object(pairs.into_iter().map(|(k, v)| (k.to_owned(), v)).collect())
}

fn s(value: &str) -> Json {
    Json::String(value.to_owned())
}

#[test]
fn a_number_is_not_a_truth_value_and_a_truth_value_is_not_a_number() {
    let answer = |text| rules::verify_age(payload(text).as_ref(), 18, true);
    assert_eq!(answer(r#"{"passed":true,"age":18}"#), Some(true));
    assert_eq!(answer(r#"{"passed":1,"age":18}"#), None);
    assert_eq!(answer(r#"{"passed":true,"age":true}"#), None);
}

#[test]
fn a_result_is_written_back_with_its_keys_in_order() {
    let event = reply::custom_method_invoked("7", r#"{"b":1.50,"a10":[true,null,],"a9":"x/y"}"#);
    assert_eq!(event.data, r#"{"req_id":"7","result":{"a9":"x\/y","a10":[true,null],"b":1.5}}"#);
}

#[test]
fn deep_nesting_ends_at_the_limit() {
    let nested = |depth: usize| "[".repeat(depth) + &"]".repeat(depth);
    assert!(json::parse(nested(512).as_bytes()).is_some());
    assert!(json::parse(nested(513).as_bytes()).is_none());
}

#[test]
fn photo_downloads_use_the_photo_notice() {
    for name in ["photo.avif", "Фото.AviF", "صورة.AVIF", "photo.JFIF", "photo.jpe", "drawing.BmP", "art.JXL", "anim.apng", "a.jif", "a.jfi", "a.pjpeg", "a.PJP"] {
        let url = "https://example.com/photo";
        let data = payload(&format!(r#"{{"url":"{url}","file_name":"{name}"}}"#));
        assert_eq!(
            rules::download_request(data.as_ref()),
            Some(rules::Download::File { url, file_name: name.to_owned(), kind: rules::DownloadKind::Photo })
        );
    }
    for name in ["photo.avif.zip", "photo.jfif.zip", "notjpe", "drawing.bmp.txt", "art.jxl.zip", "notapng"] {
        assert_eq!(rules::download_kind(name), rules::DownloadKind::File);
    }
}

#[test]
fn a_long_file_name_keeps_its_extension() {
    let name = rules::sanitize_download_file_name(&format!("{}.jpg", "a".repeat(400))).unwrap();
    assert_eq!(name.len(), 255);
    assert_eq!(rules::download_kind(&name), rules::DownloadKind::Photo);
}

#[test]
fn video_downloads_use_the_video_notice() {
    for name in ["clip.mp4", "clip.MOV", "a.3gp", "a.3G2", "a.qt", "a.mpg", "a.MPEG", "a.avi"] {
        let url = "https://example.com/video";
        let data = payload(&format!(r#"{{"url":"{url}","file_name":"{name}"}}"#));
        assert_eq!(
            rules::download_request(data.as_ref()),
            Some(rules::Download::File { url, file_name: name.to_owned(), kind: rules::DownloadKind::Video })
        );
    }
    for name in ["clip.mp4.zip", "a.3gp.txt", "notmpg", "a.mpegx"] {
        assert_eq!(rules::download_kind(name), rules::DownloadKind::File);
    }
}

#[test]
fn verify_age_never_traps_and_matches_username_case_insensitively() {
    assert!(!rules::is_verify_age_bot(None, ""));
    assert!(!rules::is_verify_age_bot(Some(""), ""));
    assert!(rules::is_verify_age_bot(Some("VerifyBot"), "verifybot"));
    assert!(!rules::is_verify_age_bot(Some("other"), "verifybot"));

    let bad_cases = [
        obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(f64::NAN)))]),
        obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(f64::INFINITY)))]),
        obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(f64::NEG_INFINITY)))]),
        obj(vec![("passed", Json::Bool(true)), ("age", Json::Bool(true))]),
        obj(vec![("passed", Json::Number(Number::Signed(1))), ("age", Json::Number(Number::Double(25.0)))]),
    ];
    for bad in &bad_cases {
        assert_eq!(rules::verify_age(Some(bad), 18, true), None);
    }
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(25.0)))])), 18, false), None);
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(1e20)))])), 18, true), Some(true));
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(-1e20)))])), 18, true), Some(false));
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(18.0)))])), 18, true), Some(true));
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(true)), ("age", Json::Number(Number::Double(17.9)))])), 18, true), Some(false));
    assert_eq!(rules::verify_age(Some(&obj(vec![("passed", Json::Bool(false)), ("age", Json::Number(Number::Double(30.0)))])), 18, true), Some(false));
}

#[test]
fn telegram_link_rejects_host_spoofing_fragments_and_control_chars() {
    assert_eq!(rules::telegram_link("/durov?start=1", "https://t.me/").as_deref(), Some("https://t.me/durov?start=1"));
    assert_eq!(rules::telegram_link("/+invite", "https://t.me").as_deref(), Some("https://t.me/+invite"));
    for path in ["", "durov", "//evil.example/x", "@evil.example/x", "https://evil.example", "/a#b", "/a\nb", "/a b", "/a\0", "/\\evil.example"] {
        assert_eq!(rules::telegram_link(path, "https://t.me/"), None, "{path:?}");
        assert_eq!(rules::telegram_link(path, "https://t.me"), None, "{path:?}");
    }
}

#[test]
fn open_link_blocks_dangerous_schemes_and_preserves_valid_external_schemes() {
    assert_eq!(
        rules::open_link(payload(r#"{"url":"  https://example.org/a?x=1  ","try_instant_view":true}"#).as_ref()),
        Some(rules::OpenLink { url: "https://example.org/a?x=1", scheme: "https".to_owned(), try_instant_view: true })
    );
    assert_eq!(
        rules::open_link(payload(r#"{"url":"mailto:a@b.example"}"#).as_ref()),
        Some(rules::OpenLink { url: "mailto:a@b.example", scheme: "mailto".to_owned(), try_instant_view: false })
    );
    assert_eq!(
        rules::open_link(payload(r#"{"url":"https://example.org/my file.html"}"#).as_ref()).map(|link| link.scheme),
        Some("https".to_owned())
    );
    for url in [
        "",
        "   ",
        "example.org/x",
        "javascript:alert(1)",
        "JAVASCRIPT:x",
        "data:text/html,x",
        "file:///etc/passwd",
        "vbscript:x",
        "blob:https://a/1",
        "about:blank",
        "https://example.org/\n",
        "https://example.org/a\nb",
    ] {
        let data = obj(vec![("url", s(url))]);
        assert_eq!(rules::open_link(Some(&data)), None, "{url:?}");
    }
}

#[test]
fn download_request_and_share_to_story_block_ssrf_and_path_traversal() {
    assert_eq!(rules::download_request(None), None);
    let numeric_url = obj(vec![("url", Json::Number(Number::Signed(7))), ("file_name", s("a.pdf"))]);
    assert_eq!(rules::download_request(Some(&numeric_url)), None);
    for url in ["http://cdn.example.com/a", "file:///etc/passwd", "https://127.0.0.1/a", "https://[::1]/a"] {
        let download = obj(vec![("url", s(url)), ("file_name", s("a.txt"))]);
        assert_eq!(rules::download_request(Some(&download)), Some(rules::Download::Reject), "{url}");
        let story = obj(vec![("media_url", s(url))]);
        assert_eq!(rules::share_to_story(Some(&story)), None, "{url}");
    }
    for name in ["", "   ", ".", "..", "../evil.pdf", "a/b.pdf", "a\\b.pdf", "a\0b.pdf"] {
        let download = obj(vec![("url", s("https://cdn.example.com/a")), ("file_name", s(name))]);
        assert_eq!(rules::download_request(Some(&download)), Some(rules::Download::Reject), "{name:?}");
    }
    for ext in [".jpg", ".jpeg", ".png", ".gif", ".tiff", ".tif", ".webp", ".heic", ".heif"] {
        let file_name = format!("p{ext}");
        let download = obj(vec![("url", s("https://cdn.example.com/a")), ("file_name", s(&file_name))]);
        assert_eq!(
            rules::download_request(Some(&download)),
            Some(rules::Download::File { url: "https://cdn.example.com/a", file_name, kind: rules::DownloadKind::Photo })
        );
    }
    for ext in [".mp4", ".mov", ".m4v", ".webm", ".mkv"] {
        let file_name = format!("v{ext}");
        let download = obj(vec![("url", s("https://cdn.example.com/a")), ("file_name", s(&file_name))]);
        assert_eq!(
            rules::download_request(Some(&download)),
            Some(rules::Download::File { url: "https://cdn.example.com/a", file_name, kind: rules::DownloadKind::Video })
        );
    }
    let file = obj(vec![("url", s("https://cdn.example.com/a")), ("file_name", s("r.pdf"))]);
    assert_eq!(
        rules::download_request(Some(&file)),
        Some(rules::Download::File { url: "https://cdn.example.com/a", file_name: "r.pdf".to_owned(), kind: rules::DownloadKind::File })
    );
    let story = obj(vec![("media_url", s("https://cdn.example.com/a.png")), ("text", s("Hi"))]);
    assert_eq!(
        rules::share_to_story(Some(&story)),
        Some(rules::ShareToStory { media_url: "https://cdn.example.com/a.png", text: Some("Hi") })
    );
}

#[test]
fn switch_inline_send_data_custom_method_and_whitelisted_bot() {
    let query = obj(vec![("query", s("q"))]);
    assert_eq!(rules::switch_inline_query(Some(&query), None), None);
    assert_eq!(rules::switch_inline_query(Some(&query), Some("  ")), None);
    let bad_types = obj(vec![("query", s("q")), ("chat_types", Json::Array(vec![s("bad")]))]);
    assert_eq!(rules::switch_inline_query(Some(&bad_types), Some("shop")), None);
    let mixed = obj(vec![
        ("query", s("q")),
        ("chat_types", Json::Array(vec![s("groups"), s("bad"), s("users"), s("groups")])),
    ]);
    assert_eq!(
        rules::switch_inline_query(Some(&mixed), Some("shop")),
        Some(rules::SwitchInline { input_text: "@shop q".to_owned(), chat_types: vec!["groups".to_owned(), "users".to_owned()] })
    );
    assert_eq!(
        rules::switch_inline_query(Some(&query), Some("shop")),
        Some(rules::SwitchInline { input_text: "@shop q".to_owned(), chat_types: vec![] })
    );

    assert_eq!(rules::send_data(Some(r#"{"data":"ok"}"#), false), None);
    for bad in [None, Some("{"), Some("{}"), Some(r#"{"data":""}"#), Some(r#"{"data":null}"#), Some(r#"{"data":123}"#), Some(r#"{"data":true}"#)] {
        assert_eq!(rules::send_data(bad, true), None, "{bad:?}");
    }
    let max_str = "a".repeat(4096);
    assert_eq!(rules::send_data(Some(&format!(r#"{{"data":"{max_str}"}}"#)), true).as_deref(), Some(max_str.as_str()));
    assert_eq!(rules::send_data(Some(&format!(r#"{{"data":"{max_str}a"}}"#)), true), None);
    assert_eq!(rules::send_data(Some(&format!(r#"{{"data":"{}"}}"#, "я".repeat(2049))), true), None);
    assert_eq!(rules::send_data(Some(r#"{"data":{"b":2,"a":1}}"#), true).as_deref(), Some(r#"{"a":1,"b":2}"#));

    assert_eq!(rules::custom_method(Some(&obj(vec![("req_id", s("1")), ("method", s("")), ("params", obj(vec![]))]))), None);
    assert_eq!(
        rules::custom_method(Some(&obj(vec![
            ("req_id", s("r1")),
            ("method", s("m")),
            ("params", obj(vec![("b", Json::Number(Number::Signed(2))), ("a", Json::Number(Number::Signed(1)))])),
        ]))),
        Some(rules::CustomMethod { request_id: "r1".to_owned(), method: "m".to_owned(), params: r#"{"a":1,"b":2}"#.to_owned() })
    );
    assert_eq!(
        rules::custom_method(Some(&obj(vec![("req_id", s("r2")), ("method", s("m")), ("params", Json::Number(Number::Signed(123)))]))).map(|m| m.params),
        Some("123".to_owned())
    );
    assert_eq!(
        rules::custom_method(Some(&obj(vec![("req_id", s("r3")), ("method", s("m")), ("params", Json::Bool(true))]))).map(|m| m.params),
        Some("true".to_owned())
    );
    assert_eq!(
        rules::custom_method(Some(&obj(vec![("req_id", s("r4")), ("method", s("m")), ("params", Json::Null)]))).map(|m| m.params),
        Some("null".to_owned())
    );

    let cfg = vec![
        Json::Number(Number::Double(f64::NAN)),
        Json::Number(Number::Double(f64::INFINITY)),
        Json::Number(Number::Double(f64::NEG_INFINITY)),
        Json::Number(Number::Double(1e30)),
        Json::Number(Number::Double(i64::MAX as f64)),
        Json::Number(Number::Double(123.5)),
        Json::Bool(true),
        Json::Number(Number::Double(42.0)),
    ];
    assert!(rules::is_whitelisted_bot(Some(42), Some(&cfg)));
    assert!(!rules::is_whitelisted_bot(Some(1), Some(&[Json::Bool(true)])));
    assert!(!rules::is_whitelisted_bot(Some(i64::MAX), Some(&[Json::Number(Number::Double(i64::MAX as f64))])));
    assert!(!rules::is_whitelisted_bot(Some(123), Some(&[Json::Number(Number::Double(123.5))])));
}

#[test]
fn popup_biometry_storage_and_emoji_status_null_duration() {
    let bad_popups = [
        obj(vec![("message", s("   "))]),
        obj(vec![("message", s(&"m".repeat(257)))]),
        obj(vec![("message", s("Hi")), ("title", s(&"t".repeat(65)))]),
        obj(vec![("message", s("Hi")), ("buttons", obj(vec![]))]),
        obj(vec![("message", s("Hi")), ("buttons", Json::Array(vec![obj(vec![("type", s("default")), ("text", s("  "))])]))]),
        obj(vec![("message", s("Hi")), ("buttons", Json::Array(vec![obj(vec![("type", s("destructive"))])]))]),
        obj(vec![("message", s("Hi")), ("buttons", Json::Array(vec![obj(vec![("type", Json::Number(Number::Signed(7))), ("text", s("Ok"))])]))]),
    ];
    for bad in &bad_popups {
        assert_eq!(rules::popup(Some(bad), "Telegram"), None);
    }
    assert_eq!(
        rules::popup(Some(&obj(vec![("message", s("Saved")), ("title", s("  "))])), "Telegram"),
        Some(rules::Popup {
            title: "Telegram".to_owned(),
            message: "Saved".to_owned(),
            buttons: vec![rules::PopupButton { id: String::new(), kind: rules::ButtonKind::Close, title: None }],
        })
    );
    let confirm = obj(vec![
        ("title", s("Confirm")),
        ("message", s("Delete?")),
        ("buttons", Json::Array(vec![
            obj(vec![("id", s("del")), ("type", s("destructive")), ("text", s("Delete"))]),
            obj(vec![("type", s("cancel"))]),
            obj(vec![("id", s("x")), ("type", s("default")), ("text", s(" "))]),
            obj(vec![("id", s("ok")), ("type", s("ok"))]),
            obj(vec![("id", s("4")), ("type", s("close"))]),
        ])),
    ]);
    assert_eq!(
        rules::popup(Some(&confirm), "Telegram").map(|popup| popup.buttons),
        Some(vec![
            rules::PopupButton { id: "del".to_owned(), kind: rules::ButtonKind::Destructive, title: Some("Delete".to_owned()) },
            rules::PopupButton { id: String::new(), kind: rules::ButtonKind::Cancel, title: None },
            rules::PopupButton { id: "ok".to_owned(), kind: rules::ButtonKind::Ok, title: None },
        ])
    );

    assert_eq!(rules::biometry_token_update(Some(&obj(vec![("token", Json::Number(Number::Signed(7)))]))), None);
    let max_token = "t".repeat(1024);
    assert_eq!(
        rules::biometry_token_update(Some(&obj(vec![("token", s(&max_token))]))),
        Some(rules::BiometryToken::Update(max_token.as_str()))
    );
    assert_eq!(
        rules::biometry_token_update(Some(&obj(vec![("token", s(&"t".repeat(1025)))]))),
        Some(rules::BiometryToken::Invalid)
    );

    assert_eq!(rules::storage_request(rules::StorageOperation::Restore, Some(&obj(vec![("req_id", Json::Number(Number::Signed(7)))])), true), None);
    assert_eq!(
        rules::storage_request(rules::StorageOperation::Restore, Some(&obj(vec![("req_id", s("r1"))])), true),
        Some(rules::StorageDecision::Fail { request_id: "r1", error: reply::StorageFailure::Key })
    );
    assert_eq!(
        rules::storage_request(rules::StorageOperation::Get, Some(&obj(vec![("req_id", s("r2")), ("key", s("k"))])), false),
        Some(rules::StorageDecision::Fail { request_id: "r2", error: reply::StorageFailure::Unknown })
    );
    assert_eq!(
        rules::storage_request(rules::StorageOperation::Save, Some(&obj(vec![("req_id", s("r3")), ("key", s("k")), ("value", Json::Null)])), true),
        Some(rules::StorageDecision::Save { request_id: "r3", key: "k", value: None })
    );
    assert_eq!(
        rules::storage_request(rules::StorageOperation::Save, Some(&obj(vec![("req_id", s("r4")), ("key", s("k")), ("value", Json::Number(Number::Signed(99)))])), true),
        Some(rules::StorageDecision::Fail { request_id: "r4", error: reply::StorageFailure::Value })
    );
    assert_eq!(
        rules::storage_request(rules::StorageOperation::Restore, Some(&obj(vec![("req_id", s("r5")), ("key", s("tok"))])), true),
        Some(rules::StorageDecision::Restore { request_id: "r5", key: "tok" })
    );
    for value in ["v".repeat(5 << 20), "\u{1}".repeat(5 << 20)] {
        let raw = format!(r#"{{"req_id":"r6","key":"k","value":{}}}"#, loom_mini_app_rules::text::script_string(&value));
        let parsed = payload(&raw);
        assert_eq!(
            rules::storage_request(rules::StorageOperation::Save, parsed.as_ref(), true),
            Some(rules::StorageDecision::Save { request_id: "r6", key: "k", value: Some(value.as_str()) })
        );
    }

    assert_eq!(
        rules::parse_emoji_status(Some(&obj(vec![("custom_emoji_id", s("12345")), ("duration", Json::Null)])), 1000),
        Ok(rules::EmojiStatus { file_id: 12345, duration: None })
    );
}

#[test]
fn emoji_status_accepts_numeric_and_string_durations() {
    for (value, duration) in [
        (Json::Null, None),
        (Json::Number(Number::Signed(0)), None),
        (Json::Number(Number::Signed(1)), Some(1)),
        (Json::Number(Number::Signed(3600)), Some(3600)),
        (Json::Number(Number::Signed(60)), Some(60)),
        (s("120"), Some(120)),
    ] {
        let data = obj(vec![("custom_emoji_id", s("12345")), ("duration", value)]);
        assert_eq!(rules::parse_emoji_status(Some(&data), 1000), Ok(rules::EmojiStatus { file_id: 12345, duration }));
    }
}

#[test]
fn emoji_status_rejects_boolean_negative_and_overflowing_durations() {
    for bad in [
        Json::Number(Number::Double(f64::NAN)),
        Json::Number(Number::Double(f64::INFINITY)),
        Json::Number(Number::Double(1.5)),
        Json::Number(Number::Signed(i32::MAX as i64)),
        Json::Bool(true),
        Json::Bool(false),
        Json::Number(Number::Signed(-1)),
        Json::Number(Number::Signed(i32::MAX as i64 + 1)),
        Json::Number(Number::Signed(i64::MAX)),
    ] {
        let data = obj(vec![("custom_emoji_id", s("12345")), ("duration", bad)]);
        assert_eq!(rules::parse_emoji_status(Some(&data), 1000), Err(rules::EmojiFailure::InvalidDuration));
    }
}
