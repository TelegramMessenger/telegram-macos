#![forbid(unsafe_code)]

use telegram_html_preview::{has_markup, summarize};

#[test]
fn only_complete_tags_within_four_mib_count_as_markup() {
    for text in [
        "",
        "<",
        "plain",
        "a < b > c",
        "<3>",
        "<div",
        "<div class='widget'",
        "</p",
        "<!--",
        "<!-->",
        "&lt;b&gt;",
        "<!--unfinished",
    ] {
        assert!(!has_markup(text.as_bytes()), "{text:?}");
    }
    for text in ["<b>", "</b>", "<br/>", "<!doctype html>", "<!---->", "<!--a-->", "1 < 2 <i>", "<div <b>"] {
        assert!(has_markup(text.as_bytes()), "{text:?}");
    }
    let limit = 4 << 20;
    assert!(has_markup(format!("{}<b>", "x".repeat(limit - 3)).as_bytes()));
    assert!(!has_markup(format!("{}<b>", "x".repeat(limit - 2)).as_bytes()));
}

#[test]
fn swift_examples() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        if line.is_empty() || line.starts_with('[') {
            continue;
        }
        let (input, answer) = line.split_once('|').unwrap();
        let (text, widget) = answer.split_once('|').unwrap();
        let html = input
            .replace("\\n", "\n")
            .replace("\\t", "\t")
            .replace("\\v", "\x0b")
            .replace("\\f", "\x0c")
            .replace("\\r", "\r");
        let summary = summarize(html.as_bytes());
        assert_eq!(summary.text, text, "{html:?}");
        assert_eq!(if summary.widget { "1" } else { "0" }, widget, "{html:?}");
        count += 1;
    }
    assert_eq!(count, 100);
}

#[test]
fn class_size_is_in_bytes() {
    for (padding, expected) in [(4090, true), (4091, false)] {
        let html = format!("<div class='widget{}'>", " ".repeat(padding));
        assert_eq!(summarize(html.as_bytes()).widget, expected);
    }
    let html = format!("<div class='widget {}'>", "é".repeat(2045));
    assert!(!summarize(html.as_bytes()).widget);
}

#[test]
fn text_and_widget_stop_at_four_mib() {
    let limit = 4 << 20;
    let html = format!("<!--{}-->text and more", "x".repeat(limit - 11));
    assert_eq!(summarize(html.as_bytes()).text, "text");
    let html = format!("{}<div class='widget'>", " ".repeat(limit));
    assert!(!summarize(html.as_bytes()).widget);
}

#[test]
fn split_scalar_is_repaired_once() {
    for width in 1..=3 {
        let prefix = "x".repeat((4 << 20) - width);
        let html = format!("{prefix}🙂<b>");
        let text = summarize(html.as_bytes()).text;
        assert!(text.strip_prefix(&prefix) == Some("�"));
    }
}

#[test]
fn damaged_bytes_are_repaired_before_the_limit() {
    let mut bytes = vec![b'x'; 4 << 20];
    bytes[0] = 0xff;
    bytes.extend_from_slice(b"abc");
    let text = summarize(&bytes).text;
    assert_eq!(text.len(), 4 << 20);
    assert!(text.starts_with("�x"));
}

#[test]
fn plain_runs_keep_the_rules_of_spaces_and_marks() {
    for (html, text) in [
        ("one two three", "one two three"),
        ("раз два  три\nчетыре ", "раз два три четыре"),
        ("a \u{300}b", "a b"),
        ("\u{600} two &amp; &x", "\u{600} two & &x"),
        ("é a\u{a0}b\u{2003}c d", "é a b c d"),
    ] {
        assert_eq!(summarize(html.as_bytes()).text, text, "{html:?}");
    }
}

#[test]
fn numbered_and_common_named_references_are_decoded_once() {
    for (html, text) in [
        ("it&#039;s &#x27;ok&#X27; &#39;", "it's 'ok' '"),
        ("&copy; 2027 &mdash; a&ndash;b &hellip; &laquo;x&raquo; &frac12;&deg;", "© 2027 — a–b … «x» ½°"),
        ("&#128512;&#x1F600; &#150; &#8364;", "😀😀 – €"),
        ("&#0; &#xD800; &#x110000; &#99999999999;", "\u{fffd} \u{fffd} \u{fffd} \u{fffd}"),
        ("&amp;#39; &amp;copy; &#; &#x; &#12 &copy &unknown;", "&#39; &copy; &#; &#x; &#12 &copy &unknown;"),
    ] {
        assert_eq!(summarize(html.as_bytes()).text, text, "{html:?}");
    }
}
