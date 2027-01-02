use telegram_document_text::markdown::{Prepared, prepare};

fn lines(parts: &[&str]) -> String {
    parts.join("\n")
}

fn accepted(source: &str) -> bool {
    prepare(source.as_bytes()).is_some()
}

fn text(prepared: &Prepared) -> String {
    String::from_utf8(prepared.text.to_vec()).unwrap()
}

fn formulas(prepared: &Prepared) -> Vec<String> {
    prepared.formulas.iter().map(|formula| String::from_utf8(formula.latex.clone()).unwrap()).collect()
}

fn only_the_last_line_is_a_formula(source: &str) {
    let prepared = prepare(source.as_bytes()).unwrap();
    assert_eq!(formulas(&prepared), ["y"], "{source:?}");
    let kept = &source[..source.len() - r"\(y\)".len()];
    assert_eq!(text(&prepared), format!("{kept}TGMDMATH0TGMD"), "{source:?}");
}

#[test]
fn fenced_code_keeps_literal_formulas() {
    for (opening, interior, closing) in [
        ("~~~~", Some("~~~"), "~~~~"),
        ("~~~", None, "~~~~~"),
        ("~~~", Some("```"), "~~~"),
        ("```", Some("~~~"), "```"),
        ("~~~", Some("~~~suffix"), "~~~"),
        ("~~~", Some("    ~~~"), "~~~"),
        ("~~~", Some("\t~~~"), "~~~"),
        ("~~~", None, "   ~~~"),
        ("~~~", None, "~~~ \t"),
        ("~~~\u{301}", None, "~~~"),
        ("~~~", Some("~~~\u{a0}"), "~~~"),
        ("```swift", None, "```"),
    ] {
        let mut parts = vec![opening];
        parts.extend(interior);
        parts.extend([r"\(x\)", closing, r"\(y\)"]);
        only_the_last_line_is_a_formula(&lines(&parts));
    }
}

#[test]
fn invalid_fence_openings_do_not_hide_formulas() {
    for opening in ["    ~~~", "\t~~~", "```bad`info"] {
        let source = format!("{opening}\n\n{}", r"\(y\)");
        assert_eq!(formulas(&prepare(source.as_bytes()).unwrap()), ["y"], "{source:?}");
    }
}

#[test]
fn an_unclosed_fence_keeps_a_literal_formula() {
    let source = "~~~\n\\(x\\)";
    let prepared = prepare(source.as_bytes()).unwrap();
    assert_eq!(text(&prepared), source);
    assert!(prepared.formulas.is_empty());
}

#[test]
fn indent_stops_at_the_first_quote_and_marks_belong_to_their_character() {
    let tabs = "\t".repeat(24);
    let quotes = "> ".repeat(64);
    assert!(accepted(&format!("{tabs}{quotes}text")));
    assert!(!accepted(&format!("{tabs} {quotes}text")));
    assert!(!accepted(&format!("{tabs}{quotes}>text")));
    assert!(accepted(&format!("{tabs}{quotes}>\u{301}text")));
    assert!(accepted(&format!("{tabs} \u{301}text")));
}

#[test]
fn fences_switch_the_line_limits_off() {
    let deep_indent = " ".repeat(97) + "hello";
    let deep_quote = "> ".repeat(65) + "hello";
    for line in [deep_indent.as_str(), &deep_quote] {
        assert!(accepted(&lines(&["~~~~", "~~~", line, "~~~~"])));
        assert!(!accepted(&lines(&["~~~~", "~~~~", line])));
        assert!(!accepted(&lines(&["    ~~~~", line])));
        assert!(!accepted(line));
    }
    assert!(!accepted(&lines(&["~~~~", &"a".repeat(32_769), "~~~~"])));
}

#[test]
fn fences_inside_containers_keep_literal_formulas() {
    let literal = r"\(x\)";
    for parts in [
        &["- item", "", "    ~~~", r"    \(x\)", "    ~~~", "", r"\(y\)"][..],
        &["1. item", "", "    ~~~", r"    \(x\)", "    ~~~", "", r"\(y\)"],
        &["> ~~~", r"> \(x\)", "> ~~~", "", r"\(y\)"],
        &["> ~~~", r"> \(x\)", "", r"\(y\)"],
        &["- item", "", "  ~~~", r"  \(x\)", "", r"\(y\)"],
        &["> - item", ">", ">   ~~~", r">   \(x\)", ">   ~~~", "", r"\(y\)"],
    ] {
        assert!(parts.iter().any(|part| part.ends_with(literal)));
        only_the_last_line_is_a_formula(&lines(parts));
    }
}

#[test]
fn html_does_not_open_a_markdown_fence() {
    let deep_indent = " ".repeat(97) + "hello";
    let deep_quote = "> ".repeat(65) + "hello";
    assert!(!accepted(&lines(&["<div>", "~~~~", "~~~", &deep_indent, "</div>"])));
    assert!(!accepted(&lines(&["<div>", "~~~", "~~~suffix", &deep_quote, "</div>"])));
}

#[test]
fn a_block_formula_does_not_cross_a_fence() {
    only_the_last_line_is_a_formula(&lines(&["$$", "~~~", "$$", "~~~", r"\(y\)"]));
}

#[test]
fn a_fence_with_crlf_line_endings_keeps_a_literal_formula() {
    let source = ["~~~", r"\(x\)", "~~~", r"\(y\)"].join("\r\n");
    assert_eq!(formulas(&prepare(source.as_bytes()).unwrap()), ["y"]);
}

#[test]
fn a_fence_after_many_blocks_keeps_a_literal_formula() {
    only_the_last_line_is_a_formula(&format!("{}~~~\n\\(x\\)\n~~~\n\\(y\\)", "paragraph\n\n".repeat(5_000)));
}

#[test]
fn a_fence_keeps_the_container_depth_limit() {
    let quotes = "> ".repeat(65);
    assert!(!accepted(&format!("{quotes}~~~\n{quotes}x\n{quotes}~~~")));
    let literal = format!("~~~\n{quotes}x\n~~~");
    assert_eq!(text(&prepare(literal.as_bytes()).unwrap()), literal);
}
