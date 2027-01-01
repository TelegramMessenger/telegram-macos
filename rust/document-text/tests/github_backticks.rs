use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, Vec<String>) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    let formulas = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex).into_owned());
    (String::from_utf8(prepared.text.into_owned()).unwrap(), formulas.collect())
}

#[test]
fn the_backticks_of_the_github_form_are_not_part_of_the_formula() {
    for source in ["$`x^2`$", "a $`x^2`$ b"] {
        let (page, formulas) = prepared(source);
        assert_eq!(formulas, vec!["x^2"], "{source}");
        assert!(!page.contains('$') && !page.contains('`'), "{source}");
    }
}

#[test]
fn other_backticks_stay_in_the_formula() {
    assert_eq!(prepared("$\\text{``q''}$").1, vec!["\\text{``q''}"]);
    assert_eq!(prepared("`$`x`$`").1, Vec::<String>::new());
}
