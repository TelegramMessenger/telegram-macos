use telegram_document_text::{Span, markdown};

fn links(source: &str) -> (String, Vec<(String, String, String)>) {
    let page = markdown::read(source.as_bytes(), |_| None).0.unwrap();
    let string = |span: Span| String::from_utf8(page.strings[span.range()].to_vec()).unwrap();
    let units: Vec<u16> = String::from_utf8(page.text.clone()).unwrap().encode_utf16().collect();
    let found = page
        .runs
        .iter()
        .filter_map(|run| {
            let link = string(run.link?);
            let title = run.title.map(string).unwrap_or_default();
            let start = run.location as usize;
            let end = start + run.length as usize;
            Some((String::from_utf16(&units[start..end]).unwrap(), link, title))
        })
        .collect();
    (String::from_utf8(page.text).unwrap(), found)
}

#[test]
fn link_titles_ending_with_escaped_backslashes_close_normally() {
    let cases = [
        (
            r#"[a](https://example.com "C:\\") and [b](https://example.org "ok")"#,
            "a and b",
            vec![
                ("a".to_owned(), "https://example.com".to_owned(), r"C:\".to_owned()),
                ("b".to_owned(), "https://example.org".to_owned(), "ok".to_owned()),
            ],
        ),
        (
            r"[a](https://example.com 'C:\\') and 'note'",
            "a and 'note'",
            vec![("a".to_owned(), "https://example.com".to_owned(), r"C:\".to_owned())],
        ),
        (
            r"[a](https://example.com (path\\))",
            "a",
            vec![("a".to_owned(), "https://example.com".to_owned(), r"path\".to_owned())],
        ),
        (
            r#"[a](https://example.com "C:\\\\") and [b](https://example.org "ok")"#,
            "a and b",
            vec![
                ("a".to_owned(), "https://example.com".to_owned(), r"C:\\".to_owned()),
                ("b".to_owned(), "https://example.org".to_owned(), "ok".to_owned()),
            ],
        ),
        (
            "[r]: https://example.com \"C:\\\\\"\n[s]: https://example.org \"ok\"\n\n[r] and [s]",
            "r and s",
            vec![
                ("r".to_owned(), "https://example.com".to_owned(), r"C:\".to_owned()),
                ("s".to_owned(), "https://example.org".to_owned(), "ok".to_owned()),
            ],
        ),
    ];
    for (source, expected_text, expected_links) in cases {
        assert_eq!(links(source), (expected_text.to_owned(), expected_links), "{source}");
    }
}

#[test]
fn link_titles_keep_escaped_delimiters_inside() {
    let cases = [
        (
            r#"[a](https://example.com "a\"b") and [b](https://example.org "ok")"#,
            "a and b",
            vec![
                ("a".to_owned(), "https://example.com".to_owned(), r#"a"b"#.to_owned()),
                ("b".to_owned(), "https://example.org".to_owned(), "ok".to_owned()),
            ],
        ),
        (
            r#"[a](https://example.com "C:\\\"") and [b](https://example.org "ok")"#,
            "a and b",
            vec![
                ("a".to_owned(), "https://example.com".to_owned(), r#"C:\""#.to_owned()),
                ("b".to_owned(), "https://example.org".to_owned(), "ok".to_owned()),
            ],
        ),
        (
            r"[a](https://example.com (foo\)))",
            "a",
            vec![("a".to_owned(), "https://example.com".to_owned(), "foo)".to_owned())],
        ),
    ];
    for (source, expected_text, expected_links) in cases {
        assert_eq!(links(source), (expected_text.to_owned(), expected_links), "{source}");
    }
}
