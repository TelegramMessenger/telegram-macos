mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn an_escaped_percent_sign_does_not_open_a_latex_comment() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let cases: [(&str, &[&str]); 5] = [
        (r"Sales rose by 50\% in \emph{May}.", &[]),
        (r"5\% and 7\% % both", &["% both"]),
        (r"end of row \\% note", &["% note"]),
        (r"100\%% full", &["% full"]),
        ("% first\n%second", &["% first", "%second"]),
    ];
    for (code, expected) in cases {
        let spans = decode(&tokenizer.tokenize("latex", code).unwrap(), code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, expected, "{code}");
    }
}
