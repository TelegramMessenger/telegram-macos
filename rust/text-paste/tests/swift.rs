#![forbid(unsafe_code)]

mod common;

use telegram_text_paste::{Run, Style, paste};

fn unhex(s: &str) -> String {
    String::from_utf8((0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()).unwrap()
}

#[test]
fn recorded_pastes() {
    for (i, line) in include_str!("swift.txt").lines().enumerate() {
        let (input, expected) = line.split_once('|').unwrap();
        let parts: Vec<_> = input
            .split_terminator(',')
            .map(|s| {
                let (text, rest) = s.split_once(':').unwrap();
                let (flags, link) = rest.split_once(':').unwrap();
                (unhex(text), flags.parse::<u8>().unwrap(), (link != "-").then(|| unhex(link)))
            })
            .collect();
        let runs: Vec<_> = parts
            .iter()
            .enumerate()
            .map(|(index, (text, flags, link))| Run {
                text,
                bold: flags & 1 != 0,
                italic: flags & 2 != 0,
                monospaced: flags & 4 != 0,
                underline: flags & 8 != 0,
                strikethrough: flags & 16 != 0,
                attachment: (flags & 32 != 0).then_some(index),
                link: link.as_deref(),
            })
            .collect();
        assert_eq!(common::answer(&paste(&runs)), expected, "Swift case {}", i + 1);
    }
}

#[test]
fn one_link_across_the_document_run_limit() {
    let count = 16_384;
    let url = "https://example.org";
    let runs = vec![Run { text: "😀", link: Some(url), ..Run::default() }; count];
    let pasted = paste(&runs);
    assert_eq!(pasted.text, "😀".repeat(count));
    assert_eq!(pasted.styles, [(0..2 * count, Style::Url(url))]);
}

#[test]
fn emphasis_inside_one_link_stays_on_its_own_words() {
    let url = "https://github.com/tbluemel/rtf.js";
    let linked = Run { underline: true, link: Some(url), ..Run::default() };
    let pasted = paste(&[
        Run { text: "this ", ..linked },
        Run { text: "pro", bold: true, italic: true, ..linked },
        Run { text: "ject", ..linked },
        Run { text: ".", ..Run::default() },
    ]);
    assert_eq!(pasted.text, "this project.");
    assert_eq!(pasted.styles, [(5..8, Style::Bold), (5..8, Style::Italic), (0..12, Style::Url(url))]);
}

#[test]
fn emphasis_survives_when_the_label_already_shows_the_address() {
    let url = "https://telegram.org/";
    let pasted = paste(&[
        Run { text: "tele", link: Some(url), ..Run::default() },
        Run { text: "gram.org", bold: true, link: Some(url), ..Run::default() },
    ]);
    assert_eq!(pasted.text, "telegram.org");
    assert_eq!(pasted.styles, [(4..12, Style::Bold)]);
}

#[test]
fn long_label_and_full_length_encoded_target() {
    let label = "a".repeat(8182);
    let url = format!("https://{}%61", &label[1..]);
    let rest = "x".repeat(400_000 - label.len());
    let pasted = paste(&[
        Run { text: &label[..4000], link: Some(&url), ..Run::default() },
        Run { text: &label[4000..], link: Some(&url), ..Run::default() },
        Run { text: &rest, italic: true, ..Run::default() },
    ]);
    assert_eq!(pasted.text, label.clone() + &rest);
    assert_eq!(pasted.styles, [(label.len()..400_000, Style::Italic)]);
}

#[test]
fn a_space_in_the_label_keeps_the_encoded_link() {
    let url = "https://example.org/Annual%20Report.pdf";
    let pasted = paste(&[
        Run { text: "📎 ", ..Run::default() },
        Run { text: "https://example.org/Annual", link: Some(url), ..Run::default() },
        Run { text: " Report.pdf", bold: true, link: Some(url), ..Run::default() },
    ]);
    assert_eq!(pasted.text, "📎 https://example.org/Annual Report.pdf");
    assert_eq!(pasted.styles, [(29..40, Style::Bold), (3..40, Style::Url(url))]);
    assert!(paste(&[Run { text: url, link: Some(url), ..Run::default() }]).styles.is_empty());
}

#[test]
fn a_hash_in_a_file_name_keeps_the_encoded_link() {
    let url = "https://example.org/Plan%231.pdf";
    let pasted = paste(&[
        Run { text: "📎 ", ..Run::default() },
        Run { text: "https://example.org/Plan", link: Some(url), ..Run::default() },
        Run { text: "#1.pdf", link: Some(url), bold: true, ..Run::default() },
    ]);
    assert_eq!(pasted.text, "📎 https://example.org/Plan#1.pdf");
    assert_eq!(pasted.styles, [(27..33, Style::Bold), (3..33, Style::Url(url))]);
    assert!(paste(&[Run { text: url, link: Some(url), ..Run::default() }]).styles.is_empty());
    let fragment = Run { text: "example.org/Plan#1", link: Some("https://example.org/Pl%61n#1"), ..Run::default() };
    assert!(paste(&[fragment]).styles.is_empty());
}

#[test]
fn an_ampersand_or_a_plus_in_a_search_term_keeps_the_encoded_link() {
    for (url, label) in [
        ("https://example.org/search?q=R%26D", "https://example.org/search?q=R&D"),
        ("https://example.org/search?q=C%2B%2B", "example.org/search?q=C++"),
        ("https://example.org/%D1%8F?q=R%26D", "https://example.org/я?q=R&D"),
    ] {
        let pasted =
            paste(&[Run { text: "🔎 ", ..Run::default() }, Run { text: label, link: Some(url), ..Run::default() }]);
        assert_eq!(pasted.styles, [(3..3 + label.encode_utf16().count(), Style::Url(url))]);
        assert!(paste(&[Run { text: url, link: Some(url), ..Run::default() }]).styles.is_empty());
    }
    for (url, label) in [
        ("https://example.org/?q=%52&lang=en", "example.org/?q=R&lang=en"),
        ("https://example.org/R%26D", "example.org/R&D"),
    ] {
        assert!(paste(&[Run { text: label, link: Some(url), ..Run::default() }]).styles.is_empty());
    }
}

#[test]
fn a_question_mark_in_a_file_name_keeps_the_encoded_link() {
    for url in ["https://example.org/Plan%3F1.pdf", "https://example.org/Plan%3f1.pdf"] {
        let pasted = paste(&[
            Run { text: "📎 ", ..Run::default() },
            Run { text: "https://example.org/Plan", link: Some(url), ..Run::default() },
            Run { text: "?1.pdf", link: Some(url), bold: true, ..Run::default() },
        ]);
        assert_eq!(pasted.text, "📎 https://example.org/Plan?1.pdf");
        assert_eq!(pasted.styles, [(27..33, Style::Bold), (3..33, Style::Url(url))]);
        assert!(paste(&[Run { text: url, link: Some(url), ..Run::default() }]).styles.is_empty());
    }
    let url = "https://example.org/Plan%3F1.pdf?dl=1";
    let run = Run { text: "example.org/Plan?1.pdf?dl=1", link: Some(url), ..Run::default() };
    assert_eq!(paste(&[run]).styles, [(0..27, Style::Url(url))]);
    for (text, url) in [
        ("example.org/Plan?file=1", "https://example.org/Pl%61n?file=1"),
        ("example.org/Plan?q=why?", "https://example.org/Plan?q=why%3F"),
        ("example.org/Plan?q=why?", "https://example.org/Pl%61n?q=why%3f"),
        ("example.org/Plan#why?", "https://example.org/Plan#why%3F"),
        ("example.org/Plan#why?", "https://example.org/Pl%61n#why%3F"),
    ] {
        assert!(paste(&[Run { text, link: Some(url), ..Run::default() }]).styles.is_empty());
    }
}

#[test]
fn encoded_ampersand_and_plus_in_a_fragment_match_the_label() {
    for (url, label) in [
        ("https://example.org/search?q=1#R%26D", "example.org/search?q=1#R&D"),
        ("https://example.org/search?q=1#C%2B%2B", "https://example.org/search?q=1#C++"),
        ("https://example.org/Pl%61n#ask?q=R%26D", "example.org/Plan#ask?q=R&D"),
        ("https://example.org/search?q=%52#ask?q=C%2B%2B", "example.org/search?q=R#ask?q=C++"),
    ] {
        assert!(paste(&[Run { text: label, link: Some(url), ..Run::default() }]).styles.is_empty(), "{url}");
    }
    for (url, label) in [
        ("https://example.org/search?q=R%26D#sec", "example.org/search?q=R&D#sec"),
        ("https://example.org/search?q=C%2B%2B#sec?a=1", "example.org/search?q=C++#sec?a=1"),
    ] {
        let pasted = paste(&[Run { text: label, link: Some(url), ..Run::default() }]);
        assert_eq!(pasted.styles, [(0..label.encode_utf16().count(), Style::Url(url))], "{url}");
    }
}

#[test]
fn strikethrough_stays_on_a_link_and_underline_does_not() {
    let url = "https://example.org/old";
    let pasted =
        paste(&[Run { text: "old price", strikethrough: true, underline: true, link: Some(url), ..Run::default() }]);
    assert_eq!(pasted.styles, [(0..9, Style::Strikethrough), (0..9, Style::Url(url))]);
    let url = "https://example.org/";
    let pasted =
        paste(&[Run { text: "example.org", strikethrough: true, underline: true, link: Some(url), ..Run::default() }]);
    assert_eq!(pasted.styles, [(0..11, Style::Strikethrough)]);
}
