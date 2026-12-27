#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::collections::BTreeMap;
use telegram_skin_folder::styled_prelude;

fn compare(cases: &str) {
    for line in cases.lines() {
        let mut fields = line.split('\t');
        let tokens = fields
            .next()
            .unwrap()
            .split(',')
            .map(|pair| {
                let (key, value) = pair.split_once('=').unwrap();
                (key.to_owned(), value.parse().unwrap())
            })
            .collect();
        let unescape = |s: &str| s.replace("\\r", "\r").replace("\\n", "\n");
        let text = unescape(fields.next().unwrap());
        let expected = unescape(fields.next().unwrap());
        assert_eq!(styled_prelude(&text, &tokens), expected, "{line}");
    }
}

#[test]
fn loom_prelude_styled() {
    compare(include_str!("prelude.txt"));
    if let Some(path) = std::env::var_os("SKIN_PRELUDE_CASES") {
        compare(&std::fs::read_to_string(path).unwrap());
    }
}

#[test]
fn keep_the_source_when_no_default_matches() {
    let source = "let rowInset = 22\nlet pageInset = 20";
    let mut tokens = BTreeMap::new();
    assert!(matches!(styled_prelude(source, &tokens), Cow::Borrowed(_)));
    tokens.insert("density".to_owned(), 125);
    assert!(matches!(styled_prelude(source, &tokens), Cow::Borrowed(_)));
}

#[test]
fn explicit_values_override_density_and_fixed_sizes_do_not_scale() {
    let tokens =
        BTreeMap::from([("density".to_owned(), 150), ("pageInset".to_owned(), 12), ("infoInset".to_owned(), 15)]);
    let source =
        "let rowInset = 14\nlet pageInset = 20\nlet infoInset = pageInset\nlet alertWidth = 280\nlet rowInset = 14\n";
    assert_eq!(
        styled_prelude(source, &tokens),
        "let rowInset = 18\nlet pageInset = 12\nlet infoInset = 15\nlet alertWidth = 280\nlet rowInset = 18\n"
    );
}
