use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, Vec<String>) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    let formulas = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex).into_owned());
    (String::from_utf8(prepared.text.into_owned()).unwrap(), formulas.collect())
}

#[test]
fn a_formula_of_several_lines_inside_a_quote_is_read_without_the_quote_marks() {
    for (source, page, latex) in [
        ("> $$\n> x\n> $$", "> TGMDMATH0TGMD", "x"),
        (">$$\r\n>x\r\n>$$\r\n", ">TGMDMATH0TGMD\n", "x"),
        ("> > $$\n> > a\n> > b\n> > $$\nc", "> > TGMDMATH0TGMD\nc", "a\nb"),
        ("- item\n\n  > \\[\n  > x\n  > \\]", "- item\n\n  > TGMDMATH0TGMD", "x"),
        ("> $$\nx\n$$", "> TGMDMATH0TGMD", "x"),
        ("> $$\n> a\n> > b\n> $$", "> TGMDMATH0TGMD", "a\n> b"),
        ("> $$ a\n> > b $$", "> TGMDMATH0TGMD", "a\n> b"),
    ] {
        assert_eq!(prepared(source), (page.to_owned(), vec![latex.to_owned()]), "{source}");
    }
}

#[test]
fn dollars_of_a_quote_that_ended_are_not_joined() {
    for source in ["> $$\n\n> x\n> $$", "> $$\n> x\n\n$$", "> $$\n- x\n$$", "> $$\n>\nx\n$$", "> $$\n> ```\n> $$\n> ```", "> $$\n> x $$ y"] {
        assert_eq!(prepared(source), (source.to_owned(), Vec::new()), "{source}");
    }
}

#[test]
fn a_quoted_formula_of_one_line_stays_inside_the_line() {
    let prepared = markdown::prepare(b"> $$x$$").unwrap();
    assert!(!prepared.formulas[0].is_block);
}
