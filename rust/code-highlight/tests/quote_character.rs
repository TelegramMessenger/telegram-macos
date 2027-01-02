mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_quote_character_literal_does_not_open_a_lisp_or_clojure_string() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for (language, literal) in [("clojure", r#"\""#), ("lisp", r##"#\""##), ("elisp", r#"?\""#), ("racket", r##"#\""##)] {
        let code = format!("(def q {literal}) ; note\n(def t \"x\")\n");
        let spans = decode(&tokenizer.tokenize(language, &code).unwrap(), &code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, ["; note"], "{language}");
    }
}

#[test]
fn a_quoted_name_after_a_backslash_in_lilypond_stays_one_string() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let code = "\\\"violin I\" % note\nc4 % two\n";
    let spans = decode(&tokenizer.tokenize("lilypond", code).unwrap(), code).unwrap();
    let strings: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::String).map(|span| &code[span.range]).collect();
    assert_eq!(strings, ["\"violin I\""]);
}
