mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_quote_inside_a_powershell_here_string_does_not_end_it() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for body in ["it's done", "say \"hi", "a ' and a \"", ""] {
        for quote in ["'", "\""] {
            let body = if body.is_empty() { String::new() } else { format!("{body}\n") };
            let string = format!("@{quote}\n{body}{quote}@");
            let code = format!("$a = {string}\n$b = 1 # note\n$c = {quote}x{quote}\n");
            let spans = decode(&tokenizer.tokenize("powershell", &code).unwrap(), &code).unwrap();
            let found = |kind| spans.iter().filter(|span| span.kind == kind).map(|span| &code[span.range.clone()]).collect::<Vec<_>>();
            assert_eq!(found(TokenKind::Comment), ["# note"], "{code}");
            assert_eq!(found(TokenKind::String), [string.clone(), format!("{quote}x{quote}")], "{code}");
        }
    }
}
