mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_backslash_before_the_closing_quote_ends_a_csharp_verbatim_string() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for first in [r#"var a = @"C:\temp\";"#, r#"var a = $@"C:\{x}\";"#, r#"var a = @$"{x}\";"#, r#"var a = @"say ""hi"" \";"#] {
        let code = format!("{first}\nvar n = 1; // note\nvar s = \"x\";\n");
        let spans = decode(&tokenizer.tokenize("csharp", &code).unwrap(), &code).unwrap();
        let comments: Vec<&str> =
            spans.iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range.clone()]).collect();
        assert_eq!(comments, ["// note"], "{code}");
        assert!(spans.iter().all(|span| span.kind != TokenKind::String || !code[span.range.clone()].contains('\n')), "{code}");
    }
}
