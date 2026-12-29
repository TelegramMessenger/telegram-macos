mod common;
use loom_asset_values::{self as codec, Limits};
use telegram_app_manifest::*;

#[test]
fn recorded_answers() {
    let cases = include_str!("swift.txt");
    assert_eq!(cases.lines().count(), 400);
    for line in cases.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), if expected == "-" { "" } else { expected }, "{input}");
    }
}

#[test]
fn valid_sizes_permissions_and_graphemes() {
    let title = "e\u{301}".repeat(48);
    let p = ["chats.read", "messages.read", "chats.read"];
    let item = Manifest::new("x.-y", &title, &p, 1600, 1200, common::ALLOWED).unwrap();
    assert_eq!(item.permissions, ["chats.read", "messages.read"]);
    assert_eq!(Manifest::parse(item.json().as_bytes(), common::ALLOWED), Ok(item));
    assert!(!valid_title(&(title + "a")));
    assert!(!valid_title("👩‍💻"));
    assert!(valid_title("مرحبا"));
    for c in ['\u{e0101}', '\u{e0120}', '\u{e017f}'] {
        assert!(!valid_title(&format!("A{c}B")));
    }
    assert!(valid_title("A\u{e0180}B"));
    assert!(valid_title(&"🇮🇹".repeat(48)));
    assert!(!valid_title("hello\u{2028}there"));
    let p = Manifest::parse(br#"{"title":"Test","id":"app"}"#, &[]).unwrap();
    assert_eq!((p.width, p.height), (360, 520));
}

#[test]
fn validation_order_and_limits() {
    use Failure::*;
    for id in ["", "1no", "Noo", "ab", "app.", "app-", "app..id", "app--id", "x y", "a/b", &"a".repeat(49)] {
        assert_eq!(Manifest::new(id, "", &["?"], 0, 0, &[]), Err(InvalidId));
    }
    assert!(valid_id(&"a".repeat(48)));
    assert_eq!(Manifest::new("abc", " A", &["?"], 0, 0, &[]), Err(InvalidTitle));
    let perms: Vec<_> = (0..17).map(|i| i.to_string()).collect();
    let names: Vec<_> = perms.iter().map(String::as_str).collect();
    assert_eq!(Manifest::new("abc", "A", &names, 0, 0, &[]), Err(TooManyPermissions));
    assert_eq!(Manifest::new("abc", "A", &[&"🌙".repeat(65)], 0, 0, &[]), Err(UnknownPermission("🌙".repeat(64))));
    assert_eq!(Manifest::new("abc", "A", &[], 240, 159, &[]), Err(InvalidSize));
    for bytes in [
        br#"{"id":"abc","title":"T","width":true}"#.as_slice(),
        br#"{"id":"abc","title":"T","width":240.1}"#,
        br#"{"id":"abc","title":"T","height":100000}"#,
        br#"{"id":"abc","title":"T","permissions":[null]}"#,
        br#"{"id":"abc","title":"T","extra":0}"#,
        br#"{"id":"abc","title":"T","width":null}"#,
    ] {
        assert_eq!(Manifest::parse(bytes, &[]), Err(InvalidManifest));
    }
    let mut bytes = br#"{"id":"abc","title":"T","width":240.0}"#.to_vec();
    bytes.resize(MAX_MANIFEST_BYTES, b' ');
    assert_eq!(Manifest::parse(&bytes, &[]).unwrap().width, 240);
    bytes.push(b' ');
    assert_eq!(Manifest::parse(&bytes, &[]), Err(InvalidManifest));
}

#[test]
fn source_and_icon() {
    let text = "ü".repeat(MAX_SOURCE_BYTES / 2);
    assert!(valid_source(&text));
    assert!(!valid_source(&(text + "a")));
    assert!(!valid_source("a\0b"));
    let mut icon = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x10\0\0\x04\0".to_vec();
    for cut in 0..24 {
        assert!(icon_size(&icon[..cut]).is_none());
    }
    icon.resize(MAX_ICON_BYTES, 0);
    assert_eq!(icon_size(&icon), Some((16, 1024)));
    icon.push(0);
    assert!(icon_size(&icon).is_none());
}

fn frame(name: &str, fields: &str, blob: &[u8]) -> Result<Vec<u8>, WireError> {
    let data = codec::json(fields.as_bytes(), Limits::STORE_REGISTRY, true, true).unwrap();
    encode(Message::named(name).unwrap(), codec::decode(&data, Limits::STORE_REGISTRY).unwrap(), blob)
}

#[test]
fn every_split_and_field_access() {
    let first = frame("hello", r#"{"a":[1],"ok":true,"text":"-2","d":3.5,"n":1,"é":"yes"}"#, &[3, 5]).unwrap();
    let pair = [first, frame("log", "{}", &[]).unwrap()].concat();
    for i in 0..=pair.len() {
        let mut reader = Reader::default();
        let mut out = reader.append(&pair[..i]).unwrap();
        out.extend(reader.append(&pair[i..]).unwrap());
        assert_eq!(out.len(), 2);
        assert!(out[0].message.from_telegram());
        assert!(!out[1].message.from_telegram());
        assert_eq!(out[0].blob, [3, 5]);
        let fields = out[0].fields().unwrap();
        assert_eq!(fields.int("text"), Some(-2));
        assert_eq!(fields.int("d"), Some(3));
        assert_eq!(fields.int("ok"), Some(1));
        assert_eq!(fields.boolean("n"), None);
        assert_eq!(fields.boolean("ok"), Some(true));
        assert_eq!(fields.list("a").unwrap().count(), 1);
        assert_eq!(fields.string("e\u{301}"), Some("yes"));
    }
}

#[test]
fn errors_discard_frames_and_reset_the_reader() {
    let good = frame("quit", "{}", &[]).unwrap();
    for (bad, expected) in [
        (vec![0; 8], WireError::TooLarge),
        (vec![1, 0, 0, 0, 0, 0, 0, 0, 255], WireError::Malformed),
        (vec![1, 0, 64, 0, 0, 0, 0, 0], WireError::TooLarge),
        (vec![1, 0, 0, 0, 1, 0, 64, 0], WireError::TooLarge),
    ] {
        let mut reader = Reader::default();
        let bytes = [good.as_slice(), &bad, &good].concat();
        assert_eq!(reader.append(&bytes).unwrap_err(), expected);
        assert_eq!(reader.append(&good).unwrap()[0].message.name(), "quit");
    }
    assert!(Message::named("other").is_none());
    let mut unknown = good;
    *unknown.last_mut().unwrap() = b'z';
    assert_eq!(Reader::default().append(&unknown).unwrap_err(), WireError::Malformed);
}

#[test]
fn limits_include_the_outer_header() {
    let keys = (0..17).map(|i| format!(r#""{i}":0"#)).collect::<Vec<_>>();
    assert_eq!(frame("log", &format!("{{{}}}", keys.join(",")), &[]), Err(WireError::TooLarge));
    assert!(frame("log", &format!("{{{}}}", keys[..16].join(",")), &[]).is_ok());
    assert_eq!(frame("log", "{}", &vec![0; MAX_BLOB_BYTES + 1]), Err(WireError::TooLarge));
    let deep = format!("{{\"k\":{}0{}}}", "[".repeat(15), "]".repeat(15));
    assert_eq!(frame("log", &deep, &[]), Err(WireError::Malformed));
}

#[test]
fn dimensions_keep_the_integer_part_of_a_decimal_that_rounds_up() {
    let below = br#"{"id":"abc","title":"A","width":239.999999999999999999}"#;
    assert_eq!(Manifest::parse(below, &[]), Err(Failure::InvalidSize));
    let inside = br#"{"id":"abc","title":"A","width":3.59999999999999999999e2}"#;
    assert_eq!(Manifest::parse(inside, &[]).unwrap().width, 359);
}
