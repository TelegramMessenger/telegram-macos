mod key_text;

use telegram_sticker_colors::key_paths::{KeyPathColor, paint_key_paths};

#[test]
fn swift_answers() {
    let mut lines = include_str!("key_paths.txt").lines();
    let mut cases = 0;
    while let (Some(input), Some(expected)) = (lines.next(), lines.next()) {
        assert_eq!(key_text::answer(&key_text::case(input)), expected, "{input}");
        cases += 1;
    }
    assert_eq!(cases, 200);
}

fn nested(groups: usize) -> Vec<u8> {
    let open = r#"{"ty":"gr","it":["#.repeat(groups - 1);
    let close = "]}".repeat(groups - 1);
    format!(r#"{{"layers":[{{"ty":4,"shapes":[{open}{close}]}}]}}"#).into_bytes()
}

#[test]
fn limits() {
    let color = [KeyPathColor { key_path: "**", rgb: [0.0; 3] }];
    assert!(paint_key_paths(&nested(256), &color).is_some());
    assert!(paint_key_paths(&nested(258), &color).is_none());
    let chain = |length: usize| {
        let assets: Vec<String> =
            (0..length).map(|i| format!(r#"{{"id":"{i}","layers":[{{"ty":0,"refId":"{}"}}]}}"#, i + 1)).collect();
        format!(r#"{{"assets":[{}],"layers":[{{"ty":0,"refId":"0"}}]}}"#, assets.join(",")).into_bytes()
    };
    assert!(paint_key_paths(&chain(255), &color).is_some());
    assert!(paint_key_paths(&chain(300), &color).is_none());
    for component in [f64::NAN, 9_007_199_254_740_992.0, -0.5, 1.5] {
        let color = [KeyPathColor { key_path: "**", rgb: [0.0, component, 0.0] }];
        assert!(paint_key_paths(&nested(2), &color).is_none(), "{component}");
    }
    for broken in ["\"\\q\"", "\"\\ud800\""] {
        let json = format!(r#"{{"layers":[{{"ty":4,"nm":{broken}}}]}}"#);
        assert!(paint_key_paths(json.as_bytes(), &color).is_none(), "{broken}");
    }
}
