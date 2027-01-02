mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_token_with_a_second_alias_keeps_its_colour() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let cases = [
        ("markdown", "Run `make all` first", "`make all`", TokenKind::Keyword),
        ("log", "12:00:01 ERROR disk is full", "ERROR", TokenKind::Important),
        ("log", "12:00:01 WARN disk is full", "WARN", TokenKind::Important),
        ("log", "12:00:01 INFO started", "INFO", TokenKind::Keyword),
        ("log", "12:00:01 DEBUG started", "DEBUG", TokenKind::Keyword),
        ("log", "12:00:01 TRACE started", "TRACE", TokenKind::Comment),
        ("mermaid", "graph TD\n  A-->B", "-->", TokenKind::Operator),
        ("pascal", "{$mode objfpc}\nbegin end.", "{$mode objfpc}", TokenKind::Property),
        ("aspnet", "<div><%-- old --%></div>", "<%-- old --%>", TokenKind::Comment),
    ];
    for (language, code, part, kind) in cases {
        let spans = decode(&tokenizer.tokenize(language, code).unwrap(), code).unwrap();
        let start = code.find(part).unwrap();
        let found = spans.iter().find(|span| span.range.start <= start && span.range.end >= start + part.len());
        assert_eq!(found.map(|span| span.kind), Some(kind), "{language}: {code}");
    }
}
