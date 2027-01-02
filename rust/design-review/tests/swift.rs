use std::fmt::Write;
use telegram_design_review::{Severity, findings};

#[test]
fn spacing_tokens_match_whole_values() {
    use telegram_design_review::review;
    let source = ".margin(leading: 34.5, top: 25)\n.padding(h: 140)\n.margin(h: 200)\n.padding(h: 20 + extra)";
    assert_eq!(review(source, 60), []);
    for (source, token) in [
        (".margin(leading: 34, top: 25)", "headerInset"),
        (".padding(h: 140).padding(h: 14)", "rowInset"),
        (".margin(h: 20 )", "pageInset"),
        (".padding(h: 20,", "pageInset"),
    ] {
        let found = review(source, 60);
        assert_eq!(found.len(), 1);
        assert!(found[0].fix.contains(token));
    }
}

#[test]
fn matches_swift() {
    for case in include_str!("swift.txt").split("\n===\n") {
        let (source, expected) = case.split_once("\n---\n").unwrap();
        let mut rows = String::new();
        for f in findings(source, 60).unwrap() {
            let severity = match f.severity {
                Severity::Error => "error",
                Severity::Warning => "warning",
                Severity::Info => "info",
            };
            writeln!(rows, "{}\t{}\t{}\t{}\t{}\t{}\t{}", f.line, f.rule, severity, f.code, f.problem, f.fix, f.guide)
                .unwrap();
        }
        assert_eq!(rows.trim_end_matches('\n'), expected.trim_end_matches('\n'), "{source}");
    }
}

#[test]
fn keeps_the_highest_priority_even_when_it_comes_last() {
    let source = "state xs from feed\nfor x in xs {\nText(\"A long title\")\nText(\"Next title\")\n.animation(1)\n}";
    let all = findings(source, 60).unwrap();
    assert_eq!(
        all.iter().map(|f| f.rule).collect::<Vec<_>>(),
        ["row-animation", "missing-states", "slow-motion", "literal-text", "literal-text"]
    );
    for n in 0..=all.len() {
        assert_eq!(findings(source, n).unwrap(), all[..n]);
    }
}

#[test]
fn tracks_a_card_reopened_on_the_same_line() {
    let found = findings("Card { } {\n} Card {", 60).unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!((found[0].line, found[0].rule), (2, "nested-card"));
}

#[test]
fn leaves_the_entire_review_to_swift_on_refusal() {
    for source in [
        "a\r\nb",
        "e\u{301}",
        "Text(\"你好 世界\")",
        "\u{200b}",
        "\0",
        "spacing: ２",
        "keyframes(scale: [1,0x1.2p2,1])",
    ] {
        assert!(findings(source, 60).is_none());
    }
    assert!(findings("", 257).is_none());
    assert!(findings(&"x".repeat(2 * 1024 * 1024 + 1), 60).is_none());
}

#[test]
fn review_handles_all_refused_sources() {
    use telegram_design_review::review;
    assert_eq!(review("a\r\nText(\"hello world\")", 60)[0].line, 1);
    assert_eq!(review("Text(\"你好 世界\")", 60)[0].rule, "literal-text");
    assert_eq!(review("keyframes(scale: [1,0x1.2p2,1])", 60)[0].rule, "bounce");
    assert_eq!(review("spacing: ２", 60).len(), 0);
    assert_eq!(review("Text(\"e\u{301} ok\")", 60)[0].rule, "literal-text");
    assert_eq!(review("\"#ＡＢＣ\"", 60)[0].problem, "#ＡＢＣ is a fixed colour: it won't follow the day and night themes or the accent.");
    assert_eq!(review("Text(\"a b c\")", 0).len(), 0);
    assert_eq!(review("Text(\"a b c\")", 300).len(), 1);
}

#[test]
fn off_scale_spacing_is_found_before_a_space_and_a_closing_bracket() {
    use telegram_design_review::review;
    for source in [
        "VStack(spacing: 13 )",
        "VStack(spacing: 13 , alignment: .leading)",
        "VStack(spacing: 13\u{a0})",
        "VStack(spacing: 13 ) { Text(\"é\u{301}\") }\nHStack(spacing: ２)",
    ] {
        let found = review(source, 60);
        assert!(found.iter().any(|f| f.rule == "off-scale-spacing" && f.line == 1), "{source:?}: {found:?}");
    }
    for source in ["VStack(spacing: 12 )", "VStack(spacing: 13.5 )", "VStack(spacing: 13 + extra)", "VStack(spacing: 4 )"] {
        assert!(review(source, 60).iter().all(|f| f.rule != "off-scale-spacing"), "{source:?}");
    }
}

#[test]
fn untokenized_gap_radius_and_row_height_are_found_before_a_space_and_a_comma() {
    use telegram_design_review::review;
    for source in [
        "Spacer().frame(height: 20 )",
        "Spacer().frame(height: 20\u{a0})",
        "Spacer().frame(height: 20 , width: 1)",
        "Card { }.background(.card).cornerRadius(20 )",
        "Card { }.background(.card).cornerRadius(20\u{a0})",
        "Row().padding(h: rowInset).frame(height: 40 )",
        "Row().padding(h: rowInset).frame(height: 40 , alignment: .leading)",
    ] {
        let found = review(source, 60);
        assert!(found.iter().any(|f| f.rule == "untokenized-spacing"), "{source:?}: {found:?}");
    }
    for source in [
        "Spacer().frame(height: 20.5 )",
        "Spacer().frame(height: 200 )",
        "Spacer().frame(height: 20 + extra)",
        ".background(.card).cornerRadius(20.5 )",
        ".background(.card).cornerRadius(200 )",
        "Row().padding(h: rowInset).frame(height: 400 )",
    ] {
        assert!(review(source, 60).iter().all(|f| f.rule != "untokenized-spacing"), "{source:?}");
    }
}
