mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_quote_between_dollar_quotes_does_not_open_a_string() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let cases: [(&str, &[&str]); 3] = [
        ("SELECT $$it's$$, id FROM t WHERE name = 'a';", &["$$it's$$", "'a'"]),
        ("$$say \"hi$$ || x || \"y\"", &["$$say \"hi$$", "\"y\""]),
        ("DELIMITER $$\nSELECT 'b';\nEND $$", &["'b'"]),
    ];
    for (code, expected) in cases {
        let spans = decode(&tokenizer.tokenize("sql", code).unwrap(), code).unwrap();
        let strings: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::String).map(|span| &code[span.range]).collect();
        assert_eq!(strings, expected, "{code}");
    }
}
