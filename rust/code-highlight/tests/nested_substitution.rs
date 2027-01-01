mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

fn strings(code: &str) -> Vec<&str> {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let spans = decode(&tokenizer.tokenize("bash", code).unwrap(), code).unwrap();
    spans.into_iter().filter(|span| span.kind == TokenKind::String).map(|span| &code[span.range]).collect()
}

#[test]
fn a_quoted_substitution_inside_another_ends_the_string_at_its_own_quote() {
    for first in [r#"D="$(cd "$(dirname "$0")" && pwd)""#, r#"D="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)""#, r#"D="$(echo "$(date)")""#, "D=\"$(perl -e '\n  print (\"$x\");\n')\""] {
        let code = format!("{first}\necho done\nX=\"1\"\n");
        assert!(strings(&code).iter().all(|string| !string.contains("done")), "{code} {:?}", strings(&code));
    }
}

#[test]
fn a_parenthesis_inside_quotes_does_not_carry_the_string_on() {
    for first in [r#"x="$(grep "(" f)""#, r#"x="$(echo "a)b")""#, "x=\"$(ls # don't)\"", r#"x="$(case $1 in a) echo;; esac)""#] {
        let code = format!("{first}\necho )\ny=\"2\"\n");
        assert!(strings(&code).iter().all(|string| !string.contains('\n')), "{code} {:?}", strings(&code));
    }
}

#[test]
fn brackets_inside_a_quoted_argument_do_not_turn_the_next_lines_into_a_string() {
    let code = "A=$(python3 -c \"print(max(0, round(1, 2)))\")\nB=$(python3 -c \"print(round(3))\")\ntool -i \"$A\" -t done\n";
    assert!(strings(code).iter().all(|string| !string.contains('\n') && !string.contains("done")), "{:?}", strings(code));
}
