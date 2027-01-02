mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn the_slashes_of_an_address_do_not_start_a_stylesheet_comment() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for language in ["scss", "stylus"] {
        let code = "@import url(http://a.example/f.css); // one\na { background: url(//cdn.example/i.png); } // two\n// three\n";
        let spans = decode(&tokenizer.tokenize(language, code).unwrap(), code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, ["// one", "// two", "// three"], "{language}");
    }
}
