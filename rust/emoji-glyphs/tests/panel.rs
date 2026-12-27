mod cases;

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap())
        .collect()
}

#[test]
fn panel_matches_swift() {
    let recorded = include_str!("panel.txt");
    for (number, line) in recorded.lines().enumerate() {
        let (case, answer) = line.split_once('\t').unwrap();
        assert_eq!(cases::answer(&bytes(case)), bytes(answer), "case {number}");
    }
    assert!(recorded.lines().count() > 20);
}

#[test]
fn shared_keys_keep_every_ordered_spelling_in_its_own_row() {
    let mut rows: [Vec<&str>; 8] = Default::default();
    rows[0] = vec!["❤", "📕", "❤️", "é"];
    rows[3] = vec!["e\u{301}", "❤️"];
    let inventory = [("e\u{301}", "é"), ("❤", "❤"), ("🌸", "🌸")];
    let actual = telegram_emoji_glyphs::panel(&rows, &["❤️", "🌸"], &inventory);
    rows[0].remove(1);
    assert_eq!(actual, rows);
}

#[test]
fn absent_ordered_emoji_still_classify_new_sequences() {
    let mut rows: [Vec<&str>; 8] = Default::default();
    rows[1] = vec!["🚲"];
    rows[5] = vec!["🚲"];
    let inventory = [("x", "🚲b"), ("y", "🚲a"), ("z", "🚲🏽")];
    let actual = telegram_emoji_glyphs::panel(&rows, &[], &inventory);
    let mut expected: [Vec<&str>; 8] = Default::default();
    expected[1] = vec!["🚲a", "🚲b"];
    assert_eq!(actual, expected);
}

#[test]
fn exclusions_work_without_ordered_keys() {
    let rows = Default::default();
    let inventory = [("❤", "❤️"), ("a", "🏽")];
    assert_eq!(
        telegram_emoji_glyphs::panel(&rows, &["❤️"], &inventory),
        rows
    );
}
