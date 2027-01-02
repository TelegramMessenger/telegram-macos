mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn an_indented_or_comma_followed_end_closes_a_php_heredoc() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for mark in ["EOT", "'EOT'", "\"EOT\""] {
        for end in ["    EOT;", "EOT, 'b');", "    EOT)\n;"] {
            let code = format!("<?php\nf(<<<{mark}\n    it's EOTs\n{end} // two\necho 'x';\n");
            let spans = decode(&tokenizer.tokenize("php", &code).unwrap(), &code).unwrap();
            let comments: Vec<&str> =
                spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
            assert_eq!(comments, ["// two"], "{code}");
        }
    }
}
