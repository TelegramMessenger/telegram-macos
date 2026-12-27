#![forbid(unsafe_code)]

use telegram_screen_updates::Manifest;
use telegram_screen_updates::json::Document;

fn text(json: &str) -> Option<String> {
    let document = Document::read(json.as_bytes())?;
    let text = document.root().items()?.next()?.text()?;
    Some(text.into_owned())
}

#[test]
fn a_string_ends_at_every_place() {
    let signs = [("\\n", "\n"), ("\\\"", "\""), ("\\u00e9", "é"), ("é", "é"), ("\u{7f}", "\u{7f}"), ("я ", "я ")];
    for before in 0..70 {
        for after in [0, 1, 15, 16, 17, 40] {
            let (before, after) = ("a".repeat(before), "b".repeat(after));
            assert_eq!(text(&format!("[\"{before}\",\"{after}\"]")), Some(before.clone()));
            for (sign, meaning) in signs {
                assert_eq!(text(&format!("[\"{before}{sign}{after}\"]")), Some(format!("{before}{meaning}{after}")));
            }
            for wrong in ["\n", "\u{1f}", "\\q", "\\x", "\""] {
                assert_eq!(text(&format!("[\"{before}{wrong}{after}x\"]")), None);
            }
            assert_eq!(text(&format!("[\"{before}{after}")), None);
        }
    }
}

#[test]
fn digests_are_lowercase() {
    for sign in ["A", "z", "0", "[", "@", "É", "\u{212a}", "Σ", "İ"] {
        let digest = format!("{}{}", "Aa".repeat(31), sign.repeat(2));
        let file = format!("{{\"id\":\"a.b\",\"sha256\":\"{digest}\",\"size\":1}}");
        let manifest = format!(
            "{{\"format\":\"telegram-loom-update-v1\",\"flavour\":\"a\",\"appBuild\":\"1\",\"abi\":\"b\",\"revision\":1,\"files\":[{file}]}}"
        );
        let lowercase: String = digest.chars().flat_map(char::to_lowercase).collect();
        assert_eq!(Manifest::parse(manifest.as_bytes()).unwrap().files[0].sha256, lowercase);
    }
}

#[test]
fn a_text_with_the_same_letters_is_kept_once() {
    let keys = ["K", "\\u212a", "\\u00e9", "e\\u0301", "K", "\\u004b", "a"];
    for turn in 0..keys.len() {
        let mut keys = keys;
        keys.rotate_left(turn);
        let texts: Vec<_> = keys.iter().enumerate().map(|(index, key)| format!("\"{key}\":\"{index}\"")).collect();
        let manifest = format!(
            "{{\"format\":\"telegram-loom-update-v1\",\"flavour\":\"a\",\"appBuild\":\"1\",\"abi\":\"b\",\"revision\":1,\"files\":[],\"strings\":{{{}}}}}",
            texts.join(",")
        );
        let strings = Manifest::parse(manifest.as_bytes()).unwrap().strings;
        let first = |wanted: [&str; 3]| keys.iter().position(|key| wanted.contains(key)).unwrap().to_string();
        let mut expected =
            vec![first(["K", "\\u212a", "\\u004b"]), first(["\\u00e9", "e\\u0301", ""]), first(["a", "", ""])];
        let mut found: Vec<_> = strings.into_values().collect();
        expected.sort();
        found.sort();
        assert_eq!(found, expected);
    }
}
