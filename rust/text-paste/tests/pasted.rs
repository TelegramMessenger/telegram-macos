use telegram_text_paste::{PastedText, Run, Style, paste};

fn link<'a>(text: &'a str, url: &'a str) -> Run<'a> {
    Run { text, link: Some(url), ..Run::default() }
}

fn plain(text: &str) -> Run<'_> {
    Run { text, ..Run::default() }
}

fn styles<'a>(runs: &[Run<'a>]) -> Vec<(std::ops::Range<usize>, Style<'a>)> {
    paste(runs).styles
}

#[test]
fn a_link_that_repeats_its_label_is_plain_text() {
    for (label, url) in [
        ("https://example.com", "https://example.com"),
        ("https://example.com", "https://example.com/"),
        ("example.com", "https://example.com"),
        ("example.com", "http://example.com/"),
        ("user@example.com", "MAILTO:user@example.com"),
        ("https://example.com/привет", "https://example.com/%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82"),
        ("  https://example.com  ", "https://example.com"),
    ] {
        let PastedText { text, styles, .. } = paste(&[link(label, url)]);
        assert_eq!(text, label);
        assert_eq!(styles, [], "{label} {url}");
    }
    for (label, url) in [
        ("http://example.com", "https://example.com"),
        ("Example", "https://example.com"),
        (" ", "https://example.com"),
        ("https://example.com", ""),
        ("example.com", "https://example.com/%"),
        ("https://example.org/cafe\u{301}", "https://example.org/caf%C3%A9"),
    ] {
        let end = label.encode_utf16().count();
        assert_eq!(styles(&[link(label, url)]), [(0..end, Style::Url(url))], "{label} {url}");
    }
}

#[test]
fn outer_newlines_are_trimmed_and_ranges_follow() {
    let runs = [
        Run { bold: true, ..plain("\r\n\n") },
        Run { italic: true, ..plain("\u{2028}a\nb") },
        Run { bold: true, ..plain("c\u{85}") },
        Run { underline: true, ..plain("\n\u{2029}\n") },
    ];
    assert_eq!(paste(&runs).text, "a\nbc");
    assert_eq!(styles(&runs), [(0..3, Style::Italic), (3..4, Style::Bold)]);
}

#[test]
fn ranges_count_utf16_units() {
    let runs = [
        plain("мир 👨‍👩‍👧 "),
        Run { monospaced: true, underline: true, ..plain("😀") },
        Run { bold: true, ..plain("e\u{301}") },
    ];
    assert_eq!(paste(&runs).text, "мир 👨‍👩‍👧 😀e\u{301}");
    assert_eq!(styles(&runs), [(13..15, Style::Code), (13..15, Style::Underline), (15..17, Style::Bold)]);
}

#[test]
fn monospaced_text_ignores_bold_and_italic() {
    let both = Run { bold: true, italic: true, ..plain("a") };
    assert_eq!(styles(&[Run { monospaced: true, ..both }]), [(0..1, Style::Code)]);
    assert_eq!(styles(&[both]), [(0..1, Style::Bold), (0..1, Style::Italic)]);
}

#[test]
fn neighbouring_runs_of_one_link_are_joined_before_the_label_check() {
    let url = "https://telegram.org/";
    let same = [link("tele", url), Run { bold: true, ..link("gram.org", url) }];
    assert_eq!(styles(&same), [(4..12, Style::Bold)]);
    let site = "https://telegram.org";
    let named = [link("our ", site), Run { italic: true, ..link("site", site) }, link("x", "tg://settings")];
    assert_eq!(styles(&named), [(4..8, Style::Italic), (0..8, Style::Url(site)), (8..9, Style::Url("tg://settings"))]);
    let apart = [link("a", site), plain(" "), link("b", site)];
    assert_eq!(styles(&apart), [(0..1, Style::Url(site)), (2..3, Style::Url(site))]);
}

#[test]
fn canonically_equivalent_paths_keep_their_own_link_targets() {
    let (first, second) = ("https://example.org/caf\u{e9}", "https://example.org/cafe\u{301}");
    let runs = [link("😀", first), link("b", second)];
    assert_eq!(styles(&runs), [(0..2, Style::Url(first)), (2..3, Style::Url(second))]);
}

#[test]
fn attachments_keep_their_order() {
    let file = |index| Run { attachment: Some(index), ..plain("\u{fffc}") };
    let pasted = paste(&[plain("\n"), file(1), plain("text"), file(3)]);
    assert_eq!(pasted.text, "\u{fffc}text\u{fffc}");
    assert_eq!(pasted.attachments, [1, 3]);
}

#[test]
fn only_newlines_leave_nothing() {
    let bold = Run { bold: true, ..plain("\n") };
    for runs in [&[][..], &[plain("")], &[bold, link("\r\n", "https://telegram.org")]] {
        let pasted = paste(runs);
        assert_eq!(pasted.text, "");
        assert_eq!(pasted.styles, []);
    }
}

#[test]
fn the_nine_samples_of_the_old_mac_paste() {
    let bold = |text| Run { bold: true, ..plain(text) };
    let italic = |text| Run { italic: true, ..plain(text) };
    let code = |text| Run { monospaced: true, ..plain(text) };
    let (site, slash, mail) = ("https://telegram.org", "https://telegram.org/", "mailto:me@example.com");
    for (runs, text, expected, attachments) in [
        (vec![plain("plain")], "plain", vec![], vec![]),
        (
            vec![plain("\n\nlead"), bold(" bold"), plain(" tail\n\n")],
            "lead bold tail",
            vec![(4..9, Style::Bold)],
            vec![],
        ),
        (
            vec![italic("a"), Run { bold: true, ..italic("b") }, bold("c"), code("d"), Run { bold: true, ..code("e") }],
            "abcde",
            vec![
                (0..1, Style::Italic),
                (1..2, Style::Bold),
                (1..2, Style::Italic),
                (2..3, Style::Bold),
                (3..4, Style::Code),
                (4..5, Style::Code),
            ],
            vec![],
        ),
        (
            vec![
                Run { link: Some(site), ..bold(site) },
                plain(" and "),
                Run { link: Some(site), ..bold("named") },
                Run { link: Some(site), ..italic(" link") },
            ],
            "https://telegram.org and named link",
            vec![(0..20, Style::Bold), (25..30, Style::Bold), (30..35, Style::Italic), (25..35, Style::Url(site))],
            vec![],
        ),
        (
            vec![
                link("tele", slash),
                Run { link: Some(slash), ..bold("gram.org") },
                Run { underline: true, ..plain(" x") },
            ],
            "telegram.org x",
            vec![(4..12, Style::Bold), (12..14, Style::Underline)],
            vec![],
        ),
        (
            vec![
                Run { strikethrough: true, ..plain("strike") },
                Run { underline: true, strikethrough: true, ..plain("both") },
                plain("zero"),
            ],
            "strikebothzero",
            vec![(0..6, Style::Strikethrough), (6..10, Style::Strikethrough), (6..10, Style::Underline)],
            vec![],
        ),
        (
            vec![
                bold("мир 👨‍👩‍👧 "),
                italic("عربي"),
                Run { attachment: Some(2), ..plain(" \u{fffc}") },
                Run { underline: true, ..code("😀") },
            ],
            "мир 👨‍👩‍👧 عربي \u{fffc}😀",
            vec![(0..13, Style::Bold), (13..17, Style::Italic), (19..21, Style::Code), (19..21, Style::Underline)],
            vec![2],
        ),
        (vec![plain("\n"), plain("\n\n")], "", vec![], vec![]),
        (
            vec![link("mail me", mail), link(" me@example.com", mail)],
            "mail me me@example.com",
            vec![(0..22, Style::Url(mail))],
            vec![],
        ),
    ] {
        let pasted = paste(&runs);
        assert_eq!(pasted.text, text);
        assert_eq!(pasted.styles, expected, "{text}");
        assert_eq!(pasted.attachments, attachments, "{text}");
    }
}
