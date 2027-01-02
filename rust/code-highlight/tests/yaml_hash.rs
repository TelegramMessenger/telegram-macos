mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_hash_inside_a_yaml_value_does_not_open_a_comment() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let cases: [(&str, &str, &[&str]); 6] = [
        ("yaml", "docs: https://example.com/guide#install", &[]),
        ("yml", "- name: C# and F#", &[]),
        ("yaml", "# first\nkey: value # second\n\t# third", &["# first", "# second", "# third"]),
        ("yaml", "key: a#b #c", &["#c"]),
        ("markdown", "---\nurl: http://a.example/#top\n---\n", &[]),
        ("toml", "a = 1#note", &["#note"]),
    ];
    for (language, code, expected) in cases {
        let spans = decode(&tokenizer.tokenize(language, code).unwrap(), code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, expected, "{language}: {code}");
    }
}
