use std::time::Instant;

use telegram_document_text::markdown;

#[test]
fn prepared_source_handles_line_ends_and_formulas() {
    let plain = "# Title\n\nParagraph without math.\n\n- a\n- b\n";
    for source in [plain.to_owned(), plain.replace('\n', "\r\n")] {
        let prepared = markdown::prepare(source.as_bytes()).unwrap();
        assert_eq!(&prepared.text[..], plain.as_bytes());
        assert!(prepared.formulas.is_empty());
    }
    let mixed = "Plain\n$a^2 + b^2$ and \\(x + 1\\)\n```\n$ignored$\n```\n$$\n\\sum x\n$$\n";
    let prepared = markdown::prepare(mixed.as_bytes()).unwrap();
    assert_eq!(prepared.formulas.len(), 3);
    assert!(String::from_utf8_lossy(&prepared.text).contains("$ignored$"));
}

#[test]
fn slow_html_takes_about_as_long_as_ordinary() {
    let work = |html: String| {
        let start = Instant::now();
        let mut blocks = 0;
        markdown::html_blocks(html.as_bytes(), |_, _| blocks += 1);
        assert!(blocks < 20_000);
        start.elapsed()
    };
    let length = 200_000;
    let ordinary = "<p><a href=\"https://example.org\"><b>Some</b></a> words &amp; more</p>\n";
    let expected = work(ordinary.repeat(length / ordinary.len()));
    let paragraph = format!("<p>{}</p>", "あ".repeat(13));
    for (start, part, end) in [
        ("<div>", "<a''", "'>'"),
        ("<div>", "<a\"'\"", "'>'"),
        ("<pre>", "\n", "a</pre>"),
        ("<pre>a", "\n", "</pre>"),
        ("", &paragraph[..], ""),
    ] {
        let count = length / part.chars().count();
        assert!(work(format!("{start}{}{end}", part.repeat(count))) < expected * 50, "{start}{part:?}");
    }
}
