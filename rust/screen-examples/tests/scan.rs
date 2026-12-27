use telegram_screen_examples::{MAX_SOURCE_BYTES, MAX_SOURCES, Scan, Vocabulary, scan};

fn make(sources: &[&str]) -> Scan {
    scan(
        sources,
        &Vocabulary::new(["Screen", "Text", "Button"], ["nav", "chats"]),
    )
    .unwrap()
}

#[test]
fn tokens_are_ordered_and_counted_once_per_line() {
    let source = concat!(
        "  Screen { Text(\"Button() .mask() nav.open()\") }.padding().padding()\t\n",
        "  on open(id) { nav.open(id) }\n",
        "  let rows = from chats.dialogs\n",
        "  component Button() { Text(\"yes\") }\n",
        "  .padding()\n",
        "  // Button()\n",
    );
    let found = make(&[source, "Button()"]);
    assert_eq!(
        found.keys,
        [
            "Screen",
            "Text",
            ".padding",
            "on open",
            "nav.open",
            "chats.dialogs",
            "Button"
        ]
    );
    let positions: Vec<_> = found
        .uses
        .iter()
        .map(|item| (item.key, item.first.number, item.count))
        .collect();
    assert_eq!(
        positions,
        [
            (0, 1, 1),
            (1, 1, 2),
            (2, 1, 2),
            (3, 2, 1),
            (4, 2, 1),
            (5, 3, 1),
            (6, 1, 1)
        ]
    );
    assert_eq!(
        &source[found.uses[0].first.bytes.start as usize..found.uses[0].first.bytes.end as usize],
        "Screen { Text(\"Button() .mask() nav.open()\") }.padding().padding()"
    );
    assert_eq!(found.screens[0].uses, 0..6);
    assert_eq!(found.screens[1].uses, 6..7);
}

#[test]
fn regex_precedence_and_literal_limits_match_the_reference_shape() {
    let forty_eight = "x".repeat(48);
    let forty_nine = "y".repeat(49);
    let source = format!(
        ".transition(\"soft\").transition(\"soft\") .glass(\"{forty_eight}\") .mask(\"{forty_nine}\")\n\
         .mask(\"\") .mask(\"a\\b\") .glass\t(\"miss\") unknown.nav.open() from nav.open\n\
         Screen.foo() component Button() {{ Text() }} .transition (\"changed\")"
    );
    let found = make(&[&source]);
    assert_eq!(
        found.keys,
        [
            ".transition",
            ".transition:soft",
            ".glass",
            &format!(".glass:{forty_eight}"),
            ".mask",
            "nav.open",
            "Text",
            ".transition:changed",
        ]
    );
    assert_eq!(
        found
            .uses
            .iter()
            .find(|item| found.keys[item.key as usize] == ".mask")
            .unwrap()
            .count,
        2
    );
}

#[test]
fn an_unclosed_escaped_tail_can_leave_visible_calls() {
    let found = make(&[
        "\"x Button() \\\" nav.open() \\",
        "\"x Button() \\\" nav.open()",
    ]);
    assert_eq!(found.keys, ["Button", "nav.open"]);
    assert_eq!(found.screens[0].uses, 0..2);
    assert_eq!(found.screens[1].uses, 2..2);
}

#[test]
fn fallback_retains_original_utf8_lines_and_crlf_screens() {
    let input = "  Text(\"π\")  \nButton()\n \u{0085}.padding()\n// café";
    let out = make(&[input, "Button()\r\nScreen", "\tButton()"]);
    assert_eq!(out.keys, ["Button"]);
    assert_eq!(out.uses[0].first.number, 2);
    assert_eq!(out.screens[0].fallback, 0..2);
    assert_eq!(
        out.fallback
            .iter()
            .map(|line| line.number)
            .collect::<Vec<_>>(),
        [1, 3]
    );
    assert_eq!(
        &input[out.fallback[0].bytes.start as usize..out.fallback[0].bytes.end as usize],
        "  Text(\"π\")  "
    );
    assert!(out.screens[1].swift_only);
    assert_eq!(out.screens[1].uses, 1..1);
    assert_eq!(out.screens[2].uses, 1..2);
}

#[test]
fn slashes_joined_to_a_combining_mark_are_not_a_comment() {
    let input = "//\u{301}Button()\n// \u{301}Button()\n//";
    let out = make(&[input]);
    assert!(out.uses.is_empty());
    assert_eq!(out.fallback.len(), 1);
    assert_eq!(out.fallback[0].number, 1);
}

#[test]
fn literal_keys_keep_their_own_names_and_first_lines_across_screens() {
    let long = r#".transition("gentle")"#;
    let short = r#".mask("x")"#;
    let a = format!("{long} {short} {long}\n{short}");
    let b = format!("{short}\n{long}\n{short} {long}");
    let found = make(&[&a, &b]);
    assert_eq!(
        found.keys,
        [".transition", ".transition:gentle", ".mask", ".mask:x"]
    );
    let literals: Vec<_> = found
        .uses
        .iter()
        .filter(|item| item.key == 1 || item.key == 3)
        .map(|item| (item.key, item.first.number, item.count))
        .collect();
    assert_eq!(literals, [(1, 1, 1), (3, 1, 2), (3, 1, 2), (1, 2, 2)]);
}

#[test]
fn budget_refuses_inputs_before_scanning() {
    let vocabulary = Vocabulary::new([], []);
    assert!(scan(&vec![""; MAX_SOURCES + 1], &vocabulary).is_none());
    let block = " ".repeat(8_192);
    assert!(
        scan(
            &vec![block.as_str(); MAX_SOURCE_BYTES / block.len() + 1],
            &vocabulary
        )
        .is_none()
    );
    assert!(scan(&[], &vocabulary).unwrap().screens.is_empty());
}
