mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_hash_inside_a_bash_word_does_not_open_a_comment() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let cases = [
        ("nix run .#hello -- -v", ""),
        ("curl https://x.y/a#frag -o a", ""),
        ("git log --format=%h#%s", ""),
        ("echo $((2#101))", ""),
        ("echo `echo a`#frag --flag", ""),
        ("x=`hostname`#id", ""),
        ("echo `echo a` # all", "# all"),
        ("make # all", "# all"),
        ("make;# all", "# all"),
        ("(# all", "# all"),
        ("\t# all", "# all"),
        ("# all", "# all"),
    ];
    for (code, expected) in cases {
        let spans = decode(&tokenizer.tokenize("bash", code).unwrap(), code).unwrap();
        let comments: String = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, expected, "{code}");
    }
}
