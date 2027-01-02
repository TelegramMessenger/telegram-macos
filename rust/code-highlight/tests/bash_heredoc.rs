mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_tab_before_the_end_of_a_dashed_bash_heredoc_ends_it() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for mark in ["EOF", "'EOF'", "\"EOF\""] {
        let code = format!("cat <<-{mark}\n\tit's here\n\tEOF\necho done # note\necho 'x'\n");
        let spans = decode(&tokenizer.tokenize("bash", &code).unwrap(), &code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, ["# note"], "{code}");
    }
}

#[test]
fn a_bash_heredoc_ends_at_a_word_with_a_backslash_or_hyphens() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    for (mark, end) in [(r"\EOF", "EOF"), ("END-OF-FILE", "END-OF-FILE"), ("'END-OF-FILE'", "END-OF-FILE")] {
        let code = format!("cat <<{mark}\nit's here\n{end}\necho done # note\necho 'x'\n");
        let spans = decode(&tokenizer.tokenize("bash", &code).unwrap(), &code).unwrap();
        let comments: Vec<&str> = spans.into_iter().filter(|span| span.kind == TokenKind::Comment).map(|span| &code[span.range]).collect();
        assert_eq!(comments, ["# note"], "{code}");
    }
}
