use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, Vec<String>) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    let formulas = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex).into_owned());
    (String::from_utf8(prepared.text.into_owned()).unwrap(), formulas.collect())
}

#[test]
fn a_formula_does_not_end_inside_a_code_span() {
    for source in [
        "Set $HOME, then run `echo $HOME`.",
        "Add it to $PATH with `export PATH=/opt/bin:$PATH`.",
        "$a `b$` c",
        "Use $dir and ``ls `pwd`/$dir``",
        "\\(a `b\\)` c",
    ] {
        assert_eq!(prepared(source), (source.to_owned(), Vec::new()), "{source}");
    }
}

#[test]
fn shorter_or_longer_backticks_inside_code_do_not_expose_a_formula() {
    for (outer, inner) in [("``", "`"), ("`", "``"), ("```", "``")] {
        let example = format!("Use {inner}x{inner} and $y$");
        let source = format!("Example: {outer}{example}{outer} then $z$");
        let (text, formulas) = prepared(&source);
        assert_eq!(formulas, ["z"], "{source}");
        let page = markdown::read(text.as_bytes(), |_| None).0.unwrap();
        assert!(String::from_utf8(page.text).unwrap().contains(&example));
    }
    let source = "``Use `a` and $b$`` $c$ ``Use `d` and $e$`` $f$";
    assert_eq!(prepared(source).1, ["c", "f"]);
    assert_eq!(prepared("`a` $b$ `c` $d$").1, ["b", "d"]);
}

#[test]
fn formulas_beside_code_spans_are_still_read() {
    assert_eq!(prepared("`$a` and $x$ and `b$`").1, vec!["x"]);
    assert_eq!(prepared("$\\text{\\`a}$ or `c`").1, vec!["\\text{\\`a}"]);
    assert_eq!(prepared("$a`$ alone").1, vec!["a`"]);
}
