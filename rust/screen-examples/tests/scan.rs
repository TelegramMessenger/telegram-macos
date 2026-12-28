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
fn matches_are_found_at_every_place_of_a_line() {
    for before in 0..20 {
        for inside in 1..20 {
            let line = format!(
                "{}1 Screen {{ Text(\"{} \\\" nav.a(\").mask(\"{}\") }} nav.open() from chats.list",
                "7".repeat(before),
                "x".repeat(inside),
                "y".repeat(inside),
            );
            let indent = " ".repeat(before);
            let source = format!("{indent}{line}\n\n\t{line}{indent}\t");
            let found = make(&[&source]);
            let literal = format!(".mask:{}", "y".repeat(inside));
            let keys = [
                "Screen",
                "Text",
                ".mask",
                &literal,
                "nav.open",
                "chats.list",
            ];
            assert_eq!(found.keys, keys);
            for (key, item) in (0..).zip(&found.uses) {
                let first = &item.first;
                assert_eq!((item.key, first.number, item.count), (key, 1, 2));
                assert_eq!(
                    &source[first.bytes.start as usize..first.bytes.end as usize],
                    line
                );
            }
        }
    }
}

#[test]
fn many_names_keep_their_own_keys() {
    let calls: Vec<String> = (0..5_000).map(|name| format!(".a{name}()")).collect();
    let source = [calls.join(" "), calls.join("\n")].join("\n");
    let found = make(&[&source, &source]);
    assert_eq!(found.keys.len(), calls.len());
    for (index, item) in found.uses.iter().enumerate() {
        let name = index % calls.len();
        assert_eq!(
            (item.key, item.first.number, item.count),
            (name as u32, 1, 2)
        );
        assert_eq!(calls[name], format!("{}()", found.keys[name]));
    }
    assert_eq!(found.uses.len(), calls.len() * 2);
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

#[test]
fn scan_all_handles_unicode_crlf_and_combining_slashes() {
    use telegram_screen_examples::scan_all;
    let vocabulary = Vocabulary::new(["Screen", "Text", "Button"], ["nav", "chats"]);
    let found = scan_all(
        &[
            "  Text(\"π\")  \nButton()\n \u{0085}.padding()\n// café",
            "Button()\r\nScreen()",
            "//\u{301}Button()\n// \u{301}Button()",
        ],
        &vocabulary,
    );
    assert_eq!(found.keys, ["Text", "Button", ".padding", "Screen"]);
    assert_eq!(found.screens[0].uses, 0..3);
    assert_eq!(found.screens[1].uses, 3..5);
    assert_eq!(found.screens[2].uses, 5..6);
    assert_eq!(found.uses[3].first.number, 1);
    assert_eq!(found.uses[4].first.number, 1);
    assert_eq!(found.uses[5].first.number, 1);
}
