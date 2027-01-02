use telegram_rich_text_copy::{Style::*, copy};

#[test]
fn a_link_on_the_next_line_starts_after_the_break() {
    let link = Link("https://example.org");
    for line in ["Details\n", "📌 מידע\r\n"] {
        let start = line.encode_utf16().count() as isize;
        let result = copy(&format!("{line}Open"), &[(start..start + 4, link)]);
        assert!(result.html.contains(r#"<br><a href="https://example.org">Open</a>"#), "{}", result.html);
    }
}

#[test]
fn a_link_inside_styled_text_does_not_take_the_break_above_it() {
    for (style, tag) in [(Bold, "b"), (Italic, "i"), (Underline, "u"), (Strikethrough, "s")] {
        for breaks in 0..=3 {
            let text = format!("📚 Docs{}Open", "\n".repeat(breaks));
            let end = text.encode_utf16().count() as isize;
            let result = copy(&text, &[(0..end, style), (end - 4..end, Link("https://example.org"))]);
            let expected = format!(
                r#"<{tag}>📚 Docs{}</{tag}><a href="https://example.org"><{tag}>Open</{tag}></a>"#,
                "<br>".repeat(breaks)
            );
            assert!(result.html.contains(&expected), "{}", result.html);
        }
    }
}

#[test]
fn links_in_a_quote_do_not_take_the_preceding_line_break() {
    for separator in ["\n", "\r\n"] {
        let heading = "📚 מקורות";
        let text = format!("{heading}{separator}Docs\nNews");
        let docs = (heading.encode_utf16().count() + separator.len()) as isize;
        let end = docs + 9;
        let result = copy(&text, &[
            (0..end, Quote),
            (docs..docs + 4, Link("https://example.org/docs")),
            (docs + 5..end, Link("https://example.org/news")),
        ]);
        assert_eq!(
            result.html,
            format!(r#"<meta charset="utf-8"><blockquote style="white-space:pre-wrap">{heading}<br><a href="https://example.org/docs">Docs</a><br><a href="https://example.org/news">News</a></blockquote>"#)
        );
    }
}

#[test]
fn a_blank_line_in_a_quote_stays_outside_the_link_below_it() {
    for breaks in 1..=3 {
        let text = format!("Agenda{}Docs", "\r\n".repeat(breaks));
        let end = text.encode_utf16().count() as isize;
        let result = copy(&text, &[(0..end, Quote), (end - 4..end, Link("https://example.org"))]);
        let expected = format!(r#"Agenda{}<a href="https://example.org">Docs</a>"#, "<br>".repeat(breaks));
        assert!(result.html.contains(&expected), "{}", result.html);
    }
}

#[test]
fn copy_keeps_paragraph_breaks_before_blocks() {
    let heading = "Bookmark on table";
    let flow = r#"<span style="white-space:pre-wrap">"#;
    for (style, block) in [
        (Quote, r#"<blockquote style="white-space:pre-wrap">text</blockquote>"#),
        (Pre, "<pre><code>text</code></pre>"),
    ] {
        for breaks in 1..=3 {
            let text = format!("{heading}{}text\n\n\t\n\n\u{a0}", "\n".repeat(breaks));
            let start = (heading.len() + breaks) as isize;
            let result = copy(&text, &[(start..start + 4, style)]);
            let explicit = "<br>".repeat(breaks - 1);
            assert_eq!(
                result.html,
                format!(
                    "<meta charset=\"utf-8\">{flow}{heading}{explicit}</span>{block}{flow}<br>\t<br><br>\u{a0}</span>"
                )
            );
        }
    }
    assert_eq!(
        copy("a\n\nq\n\nb", &[(3..4, Quote)]).html,
        format!(
            "<meta charset=\"utf-8\">{flow}a<br></span><blockquote style=\"white-space:pre-wrap\">q</blockquote>{flow}<br>b</span>"
        )
    );
}

#[test]
fn only_visible_marks_offer_rich_text() {
    let reversed = std::ops::Range { start: 2, end: 1 };
    let marks = [(0..1, Link("file:a")), (1..2, Bold), (3..4, Italic), (4..4, Pre), (reversed, Code)];
    assert!(!copy("a\0😀", &marks).is_styled);
    assert!(copy("a\0😀", &[(2..3, Bold)]).is_styled);
    assert!(copy("\n", &[(0..1, Quote)]).is_styled);
}

#[test]
fn budgets_count_encoded_bytes_before_html_escaping() {
    let exact = format!("tg:{}&é", "x".repeat((1 << 20) - 10));
    let large = format!("{exact}x");
    let result = copy("abc", &[(0..1, Link(&large)), (1..2, Link(&exact)), (2..3, Link("tg:a"))]);
    assert_eq!(result.html.matches("<a ").count(), 1);
    assert_eq!(result.rtf.matches("HYPERLINK").count(), 1);
    assert!(result.html.contains("&amp;%C3%A9\">b</a>c"));
    assert!(result.rtf.contains("&%C3%A9\"}}{\\fldrslt {b}}}{c}"));
}

#[test]
fn each_writer_pays_for_its_own_reopenings() {
    let url = format!("tg:{}", "x".repeat((1 << 19) - 3));
    let marks = [(0..3, Link(&url)), (3..4, Link("tg:b"))];
    let lines = copy("a\nbc", &marks);
    assert!(lines.html.contains("href=\"tg:b\""));
    assert!(!lines.rtf.contains("tg:b"));
    let blocks = copy("abcd", &[marks[0].clone(), marks[1].clone(), (1..2, Quote)]);
    assert!(!blocks.html.contains("tg:b"));
    assert!(blocks.rtf.contains("HYPERLINK \"tg:b\""));
}

#[test]
fn the_last_link_at_the_same_start_wins() {
    let url = format!("https:{}", "a".repeat(65536));
    let mut marks = vec![(0..2, Link(&url)); 20000];
    marks.push((0..1, Link("tg:a")));
    let result = copy("ab", &marks);
    assert!(result.html.contains("<a href=\"tg:a\">a</a><a href=\"https:"));
    assert_eq!(result.rtf.matches("HYPERLINK").count(), 2);
}

#[test]
fn plain_runs_stop_at_style_changes_and_both_writers_escapes() {
    let result = copy("abcdefghij0123456789&<>{}\\\"🙂", &[(0..10, Bold), (10..20, Italic)]);
    assert!(result.html.contains("<b>abcdefghij</b><i>0123456789</i>&amp;&lt;&gt;{}\\&quot;🙂"));
    assert!(result.rtf.contains(r#"{\b abcdefghij}{\i 0123456789}{&<>\{\}\\"\u-10179?\u-8638?"#));
}

#[test]
fn signed_units_and_ampersands_in_a_link() {
    let result = copy("\u{7fff}\u{8000}\u{ffff}😀", &[(0..5, Link("https://example.org/?a&b"))]);
    assert!(result.html.contains("href=\"https://example.org/?a&amp;b\""));
    assert!(result.rtf.contains("HYPERLINK \"https://example.org/?a&b\""));
    assert!(result.rtf.contains(r"\u32767?\u-32768?\u-1?\u-10179?\u-8704?"));
}
