#![forbid(unsafe_code)]

use std::collections::HashSet;
use telegram_screen_examples::{Vocabulary, prelude_components, scan};

#[test]
fn swift_component_names_feed_the_example_index() {
    let source = concat!(
        "component Card(text) {}\n\t component Item_42\ncomponent Card\n",
        "type Message {}\n// component Sample\ncomponent  Extra\ncomponent\tTabbed\n",
        "component lower\ncomponent _Hidden\ncomponent 3D\ncomponent Éclair\n",
        "component Prefixé\ncomponent Bare-mark\ncomponent A\u{301}\n",
    );
    let names = prelude_components(source);
    assert_eq!(
        names,
        HashSet::from(["Card", "Item_42", "Prefix", "Bare", "A"])
    );
    let vocabulary = Vocabulary::new(names, []);
    let found = scan(&["Card { Item_42() Message() Sample() }"], &vocabulary).unwrap();
    assert_eq!(found.keys, ["Card", "Item_42"]);
}

#[test]
fn swift_multiline_anchors() {
    for separator in [
        "\n", "\r", "\r\n", "\u{b}", "\u{c}", "\u{85}", "\u{2028}", "\u{2029}",
    ] {
        let source = format!("🙂{separator}component Break{separator}\tcomponent Tabbed");
        assert_eq!(
            prelude_components(&source),
            HashSet::from(["Break", "Tabbed"])
        );
    }
    for prefix in ["\u{feff}", "\u{a0}", "\u{2003}", "\u{1c}", "\0"] {
        assert!(prelude_components(&format!("{prefix}component NotAtStart")).is_empty());
    }
}
