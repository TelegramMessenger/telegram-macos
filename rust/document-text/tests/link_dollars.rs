use telegram_document_text::markdown;

#[test]
fn a_unicode_path_keeps_the_query_in_the_link() {
    for folder in ["資料", "Résumé", "Отчёты", "Reports"] {
        let url = format!("https://graph.microsoft.com/v1.0/me/drive/root:/{folder}:/children?$select=name&$top=5");
        let source = format!("[Files]({url})");
        let prepared = markdown::prepare(source.as_bytes()).unwrap();
        assert!(prepared.formulas.is_empty(), "{source}");
        let page = markdown::read(&prepared.text, |_| None).0.unwrap();
        let original = markdown::read(source.as_bytes(), |_| None).0.unwrap();
        assert_eq!(page.text, b"Files");
        assert_eq!(
            &page.strings[page.runs[0].link.unwrap().range()],
            &original.strings[original.runs[0].link.unwrap().range()]
        );
        for link in [source, format!("<{url}>")] {
            let line = format!("{link}，其中$x$为变量");
            let prepared = markdown::prepare(line.as_bytes()).unwrap();
            assert_eq!(prepared.formulas.len(), 1);
            assert_eq!(prepared.formulas[0].latex, b"x");
        }
    }
}
