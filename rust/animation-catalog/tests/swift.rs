#![forbid(unsafe_code)]

use telegram_animation_catalog::read;

fn compare(cases: &str) {
    for line in cases.lines() {
        let (json, expected) = line.split_once('\t').unwrap();
        let mut catalog = read(json.as_bytes()).unwrap();
        let channel = catalog.channel_id.map_or_else(|| "-".to_owned(), |id| id.to_string());
        let mut fields = vec![channel, catalog.username];
        catalog.downloads.sort_by(|a, b| a.0.cmp(&b.0));
        for (key, entry) in catalog.downloads {
            fields.extend([
                key,
                entry.name,
                entry.ext,
                entry.sha256,
                entry.size.to_string(),
                entry.message_id.to_string(),
            ]);
        }
        assert_eq!(fields.join("|"), expected, "{json}");
    }
}

#[test]
fn remote_animation_manifest_downloads() {
    compare(include_str!("swift.txt"));
    if let Some(path) = std::env::var_os("ANIMATION_CATALOG_CASES") {
        compare(&std::fs::read_to_string(path).unwrap());
    }
}

#[test]
fn refuse_incomplete_or_mistyped_entries_even_without_a_channel() {
    let source = include_str!("swift.txt").split_once('\t').unwrap().0;
    for end in 0..source.len() {
        assert!(read(&source.as_bytes()[..end]).is_none());
    }
    for bad in ["null", "true", "1.25", "2147483648", "-2147483649", "\"1\""] {
        let text =
            source.replace("\"messageId\":1", &format!("\"messageId\":{bad}")).replace("9223372036854775807", "0");
        assert!(read(text.as_bytes()).is_none());
    }
    assert!(read(&[0xff]).is_none());
}

#[test]
fn extension_default_and_file_size_limit() {
    let source = include_str!("swift.txt").split_once('\t').unwrap().0;
    let valid = source.replace("\"size\":1", "\"ext\":null,\"size\":2097152");
    let catalog = read(valid.as_bytes()).unwrap();
    assert_eq!(catalog.downloads[0].0, "é.tgs");
    assert_eq!(catalog.downloads[0].1.message_id, 2);
    let oversized = valid.replace("2097152", "2097153");
    assert!(read(oversized.as_bytes()).unwrap().downloads.is_empty());
}

#[test]
fn only_one_leading_byte_order_mark_is_allowed() {
    let source = include_str!("swift.txt").split_once('\t').unwrap().0;
    let original = read(source.as_bytes()).unwrap();
    assert_eq!(read(format!("\u{feff}{source}").as_bytes()), Some(original));
    assert!(read(format!("\u{feff}\u{feff}{source}").as_bytes()).is_none());
    for name in ["n\0ews", "n\u{feff}ews", r"n\ufEfFews", r"n\\uFEFFews", r"\u006e\ufeffews"] {
        assert!(read(source.replace("news", name).as_bytes()).is_none(), "{name}");
    }
    for (name, expected) in [(r"n\u0065ws", "news"), (r"n\\u", r"n\u"), (r"n\\UFEFF", r"n\UFEFF"), ("雪", "雪")] {
        assert_eq!(read(source.replace("news", name).as_bytes()).unwrap().username, expected);
    }
}

fn manifest(entries: &str, channel_id: i64, username: &str) -> String {
    format!(r#"{{"version":1,"channelId":{channel_id},"username":"{username}","entries":[{entries}]}}"#)
}

fn duck() -> String {
    format!(r#"{{"name":"duck","sha256":"{}","size":10,"remote":true,"messageId":7}}"#, "a1".repeat(32))
}

#[test]
fn only_valid_remote_entries_are_downloaded() {
    let entry = duck();
    let valid = entry.replace(r#""size":10"#, r#""size":2097152"#);
    assert_eq!(read(manifest(&valid, 1, "channel").as_bytes()).unwrap().downloads.len(), 1);
    let invalid = [
        entry.replace(r#""remote":true"#, r#""remote":false"#),
        entry.replace(r#""messageId":7"#, r#""messageId":0"#),
        entry.replace(r#""size":10"#, r#""size":0"#),
        entry.replace(r#""size":10"#, r#""size":2097153"#),
        entry.replace(&"a1".repeat(32), &"a".repeat(63)),
        entry.replace(&"a1".repeat(32), &"A".repeat(64)),
        entry.replace(r#""name":"duck""#, r#""name":"duck","ext":"""#),
        entry.replace(r#""name":"duck""#, r#""name":"duck","ext":"../x""#),
        entry.replace(r#""name":"duck""#, r#""name":"duck","ext":"toolongext""#),
    ];
    for entry in invalid {
        assert!(read(manifest(&entry, 1, "channel").as_bytes()).unwrap().downloads.is_empty(), "{entry}");
    }
}

#[test]
fn last_valid_entry_wins_for_the_same_file() {
    let first = duck();
    let second = first.replace(r#""messageId":7"#, r#""messageId":8"#);
    let invalid =
        first.replace(r#""messageId":7"#, r#""messageId":9"#).replace(r#""remote":true"#, r#""remote":false"#);
    let entries = [first, second, invalid].join(",");
    let catalog = read(manifest(&entries, 1, "channel").as_bytes()).unwrap();
    assert_eq!(catalog.downloads.len(), 1);
    assert_eq!(catalog.downloads[0].0, "duck.tgs");
    assert_eq!(catalog.downloads[0].1.message_id, 8);
}

#[test]
fn nothing_is_downloaded_without_a_channel() {
    let entry = duck();
    for (id, name) in [(0, "channel"), (1, "")] {
        let catalog = read(manifest(&entry, id, name).as_bytes()).unwrap();
        assert_eq!(catalog.channel_id, None);
        assert!(catalog.downloads.is_empty());
    }
}

#[test]
fn the_shipped_manifest_has_downloads() {
    let bytes =
        include_bytes!("../../../packages/LocalAnimations/Sources/LocalAnimations/Resources/remote_animations.json");
    assert!(!read(bytes).unwrap().downloads.is_empty());
}
