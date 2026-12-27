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
