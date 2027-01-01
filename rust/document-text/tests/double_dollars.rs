use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, Vec<String>) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    let formulas = prepared.formulas.iter().map(|formula| String::from_utf8_lossy(&formula.latex).into_owned());
    (String::from_utf8(prepared.text.into_owned()).unwrap(), formulas.collect())
}

#[test]
fn two_dollars_beside_other_text_leave_no_dollar_on_the_page() {
    for (source, page) in [
        ("$$E=mc^2$$.", "TGMDMATH0TGMD."),
        ("Then $$E=mc^2$$ holds.", "Then TGMDMATH0TGMD holds."),
        ("- $$E=mc^2$$", "- TGMDMATH0TGMD"),
        ("> $$E=mc^2$$", "> TGMDMATH0TGMD"),
        ("| a |\n|---|\n| $$E=mc^2$$ |", "| a |\n|---|\n| TGMDMATH0TGMD |"),
    ] {
        assert_eq!(prepared(source), (page.to_owned(), vec!["E=mc^2".to_owned()]), "{source}");
    }
    assert_eq!(prepared("$$x$$ $$y$$").0, "TGMDMATH0TGMD TGMDMATH1TGMD");
}

#[test]
fn other_dollars_stay_as_before() {
    for source in ["`$$x$$`", "\\$$x$\\$", "a $$ or $$ b", "a $$$ and $$$ b", "$$5 to $$9", "https://e.org/$$x$$", "$$x\n+y$$ done"] {
        let (page, formulas) = prepared(source);
        assert!(!formulas.iter().any(|latex| latex == "or" || latex == "and"), "{source}");
        if source != "\\$$x$\\$" {
            assert_eq!(page, source);
        }
    }
    assert_eq!(prepared("a$$x$b").0, "a$TGMDMATH0TGMDb");
}
