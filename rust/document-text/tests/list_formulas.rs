use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, Vec<String>) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    let formulas = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex).into_owned());
    (String::from_utf8(prepared.text.into_owned()).unwrap(), formulas.collect())
}

#[test]
fn a_formula_that_opens_after_a_list_marker_is_one_formula() {
    for (source, page) in [
        ("- $$\n  x\n  $$", "- TGMDMATH0TGMD"),
        ("1. $$\n   x\n   $$\n2. next", "1. TGMDMATH0TGMD\n2. next"),
        ("* \\[\n  x\n  \\]", "* TGMDMATH0TGMD"),
        ("- a\n    - $$\n      x\n      $$", "- a\n    - TGMDMATH0TGMD"),
    ] {
        assert_eq!(prepared(source), (page.to_owned(), vec!["x".to_owned()]), "{source}");
    }
}

#[test]
fn dollars_of_different_list_items_stay_text() {
    for source in ["- $$\n- and $$", "- $$\nprice\n$$", "-$$\n x\n $$x", "- \\[\n- x \\]"] {
        assert_eq!(prepared(source), (source.to_owned(), Vec::new()), "{source}");
    }
}
