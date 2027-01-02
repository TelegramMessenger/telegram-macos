use telegram_screen_examples::{Vocabulary, scan_all};

#[test]
fn quoted_calls_and_capitalized_libraries() {
    let vocabulary = Vocabulary::new(["Text"], ["Demo"]);
    let line = r#"Text("Demo.skip()").transition("softGrow").onTap { Demo.run() }"#;
    let scan = scan_all(&[line], &vocabulary);
    let keys: Vec<_> = scan.uses[scan.screens[0].uses.clone()].iter().map(|item| scan.keys[item.key as usize].as_str()).collect();
    assert_eq!(keys, ["Text", ".transition", ".transition:softGrow", "Demo.run"]);
}
