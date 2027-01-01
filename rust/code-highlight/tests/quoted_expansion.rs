mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_quoted_word_inside_a_parameter_expansion_does_not_open_a_string() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for first in [r#"run ${args[@]+"${args[@]}"}"#, r#"exec "$0" ${1+"$@"}"#, r#"cp ${link[@]+"${link[@]}"} |"#, r#"a ${x:-"y}"}"#] {
        let code = format!("{first}\necho done\nX=\"1\"\n");
        let spans = decode(&tokenizer.tokenize("bash", &code).unwrap(), &code).unwrap();
        let strings: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::String).map(|span| &code[span.range]).collect();
        assert!(strings.iter().all(|string| !string.contains('\n')), "{code} {strings:?}");
    }
}
