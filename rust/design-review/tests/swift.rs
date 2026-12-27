use std::fmt::Write;
use telegram_design_review::{Severity, findings};

#[test]
fn matches_swift() {
    for case in include_str!("swift.txt").split("\n===\n") {
        let (source, expected) = case.split_once("\n---\n").unwrap();
        let mut rows = String::new();
        for f in findings(source, 60) {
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
    let all = findings(source, 60);
    assert_eq!(
        all.iter().map(|f| f.rule).collect::<Vec<_>>(),
        ["row-animation", "missing-states", "slow-motion", "literal-text", "literal-text"]
    );
    for n in 0..=all.len() {
        assert_eq!(findings(source, n), all[..n]);
    }
}

#[test]
fn tracks_a_card_reopened_on_the_same_line() {
    let found = findings("Card { } {\n} Card {", 60);
    assert_eq!(found.len(), 1);
    assert_eq!((found[0].line, found[0].rule), (2, "nested-card"));
}

#[test]
fn handles_unicode_combining_marks_and_crlf() {
    let cjk = findings("Text(\"你好 世界\")", 60);
    assert_eq!(cjk.len(), 1);
    assert_eq!(cjk[0].rule, "literal-text");

    let cyrillic = findings("Text(\"Привет мир\")", 60);
    assert_eq!(cyrillic.len(), 1);
    assert_eq!(cyrillic[0].rule, "literal-text");

    let combining = findings("Text(\"Cafe\u{301} ok\")", 60);
    assert_eq!(combining.len(), 1);
    assert_eq!(combining[0].rule, "literal-text");

    let crlf = findings("Text(\"Hello world\")\r\n.animation(duration: 0.5)", 60);
    assert_eq!(crlf.len(), 2);
    assert_eq!(crlf[0].line, 1);
    assert_eq!(crlf[1].line, 1);
}
