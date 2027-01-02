use std::ops::Range;
use telegram_rich_text_copy::{RichTextCopy, Style, Style::*, copy};

fn html(result: &RichTextCopy) -> &str {
    result.html.strip_prefix("<meta charset=\"utf-8\">").unwrap()
}

fn flow(result: &RichTextCopy) -> &str {
    html(result).strip_prefix("<span style=\"white-space:pre-wrap\">").unwrap().strip_suffix("</span>").unwrap()
}

fn body(result: &RichTextCopy) -> &str {
    let head = "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}{\\f1\\fmodern Courier New;}}\n";
    result.rtf.strip_prefix(head).unwrap().strip_suffix('}').unwrap()
}

#[test]
fn every_style_has_its_mark() {
    for (style, html_mark, rtf_mark) in [
        (Bold, "<b>x</b>", "{\\b x}"),
        (Italic, "<i>x</i>", "{\\i x}"),
        (Underline, "<u>x</u>", "{\\ul x}"),
        (Strikethrough, "<s>x</s>", "{\\strike x}"),
        (Code, "<code>x</code>", "{\\f1 x}"),
        (
            Link("https://example.org/?a=1&b=2"),
            "<a href=\"https://example.org/?a=1&amp;b=2\">x</a>",
            "{\\field{\\*\\fldinst{HYPERLINK \"https://example.org/?a=1&b=2\"}}{\\fldrslt {x}}}",
        ),
    ] {
        let result = copy("x", &[(0..1, style)]);
        assert_eq!(flow(&result), html_mark);
        assert_eq!(body(&result), rtf_mark);
    }
    let quote = copy("x", &[(0..1, Quote)]);
    assert_eq!(html(&quote), "<blockquote style=\"white-space:pre-wrap\">x</blockquote>");
    assert_eq!(body(&quote), "\\pard\\li720 {x}");
    let pre = copy("x", &[(0..1, Pre)]);
    assert_eq!(html(&pre), "<pre><code>x</code></pre>");
    assert_eq!(body(&pre), "{\\f1 x}");
}

#[test]
fn overlapping_styles_are_split() {
    let result = copy("abcdef", &[(0..4, Bold), (2..6, Italic), (1..5, Link("tg://a")), (3..5, Bold)]);
    assert_eq!(flow(&result), "<b>a</b><a href=\"tg://a\"><b>b<i>c</i></b><b><i>de</i></b></a><i>f</i>");
    assert_eq!(
        body(&result),
        "{\\b a}{\\field{\\*\\fldinst{HYPERLINK \"tg://a\"}}{\\fldrslt {\\b b}{\\b\\i c}{\\b\\i de}}}{\\i f}"
    );
    let links = copy("abc", &[(0..3, Link("tg://a")), (1..2, Link("tg://b"))]);
    assert_eq!(flow(&links), "<a href=\"tg://a\">a</a><a href=\"tg://b\">b</a><a href=\"tg://a\">c</a>");
}

#[test]
fn blocks_keep_the_empty_lines_around_them() {
    let plain = |text: &str, marks: &[(Range<isize>, Style)]| {
        html(&copy(text, marks)).replace(" style=\"white-space:pre-wrap\"", "")
    };
    assert_eq!(plain("a\nq\nb", &[(2..3, Quote)]), "<span>a</span><blockquote>q</blockquote><span>b</span>");
    assert_eq!(plain("a\nq\nb", &[(2..4, Quote)]), "<span>a</span><blockquote>q</blockquote><span>b</span>");
    assert_eq!(
        plain("q\nr", &[(0..1, Quote), (2..3, Quote)]),
        "<blockquote>q</blockquote><span></span><blockquote>r</blockquote>"
    );
    assert_eq!(plain("q\nr", &[(0..1, Quote), (1..3, Quote)]), "<blockquote>q</blockquote><blockquote>r</blockquote>");
    assert_eq!(plain("a\nq", &[(1..3, Quote)]), "<span>a</span><blockquote>q</blockquote>");
    assert_eq!(plain("\n  if a\n\tb\n", &[(0..11, Pre)]), "<pre><code>\n  if a\n\tb\n</code></pre>");
    let result = copy("a\nq\nr\nb", &[(2..5, Quote)]);
    assert_eq!(body(&result), "{a}\\par\n\\pard\\li720 {q}\\par\n{r}\\par\n\\pard {b}");
}

#[test]
fn text_is_escaped() {
    let text = "<b>&\"\\{}\t\u{A0}é😀\u{5E9}\u{5DC}\u{202E}\r\n\u{2028}\u{0}\u{1B}\u{9F}z";
    let result = copy(text, &[(0..99, Bold)]);
    assert_eq!(flow(&result), "<b>&lt;b&gt;&amp;&quot;\\{}\t\u{A0}é😀\u{5E9}\u{5DC}\u{202E}<br><br>z</b>");
    assert_eq!(
        body(&result),
        "{\\b <b>&\"\\\\\\{\\}\\tab \\u160?\\u233?\\u-10179?\\u-8704?\\u1513?\\u1500?\\u8238?}\\par\n\\par\n{\\b z}"
    );
}

#[test]
fn only_safe_links_are_written() {
    for url in [
        "",
        "example.org",
        "//example.org",
        "javascript:alert(1)",
        " https://a",
        "java\nscript:a",
        "data:text/html,a",
        "file:///etc/passwd",
        "vbscript:a",
        "http",
        ":",
        "smb://a",
    ] {
        assert_eq!(flow(&copy("xy", &[(0..2, Link(url)), (0..1, Bold)])), "<b>x</b>y", "{url:?}");
    }
    let hostile = copy("x", &[(0..1, Link("HTTPS://a/\"><script>{\\field}\n%20é"))]);
    let url = "HTTPS://a/%22%3E%3Cscript%3E%7B%5Cfield%7D%0A%20%C3%A9";
    assert_eq!(flow(&hostile), format!("<a href=\"{url}\">x</a>"));
    assert_eq!(body(&hostile), format!("{{\\field{{\\*\\fldinst{{HYPERLINK \"{url}\"}}}}{{\\fldrslt {{x}}}}}}"));
}

#[test]
fn odd_ranges_are_harmless() {
    let result = copy(
        "a😀b",
        &[
            (isize::MIN..2, Bold),
            (2..isize::MAX, Italic),
            (2..3, Underline),
            (-5..-1, Code),
            (4..4, Quote),
            (90..99, Pre),
        ],
    );
    assert_eq!(flow(&result), "<b>a😀</b><i>b</i>");
    assert_eq!(body(&result), "{\\b a\\u-10179?\\u-8704?}{\\i b}");
}

#[test]
fn many_styles_and_long_links_stay_small() {
    let count: isize = 20_000;
    let long = format!("https://a/{}", "&".repeat(4_096));
    let text = "a\n".repeat(count as usize);
    let mut marks = vec![(0..2 * count, Link(&long))];
    for index in 0..count {
        marks.push((index..2 * count - index, [Bold, Italic, Underline, Strikethrough, Code][index as usize % 5]));
        marks.push((2 * index..2 * index + 1, Quote));
    }
    let result = copy(&text, &marks);
    assert!(result.html.len() < 12_000_000, "{}", result.html.len());
    assert!(result.rtf.len() < 6_000_000, "{}", result.rtf.len());
    let huge = format!("https://{}", "a".repeat(1 << 20));
    assert!(!copy("a", &[(0..1, Link(&huge))]).html.contains("<a"));
}

#[test]
fn random_text_is_always_well_formed() {
    let mut state = 7u64;
    let mut below = |limit: usize| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((state ^ (state >> 31)).wrapping_mul(0x9E37_79B9_7F4A_7C15) >> 32) as usize % limit
    };
    let pieces = ["b", "<", "&", "\"", "\\", "{", "}", " x", "\n", "é", "Ж", "ש", "ل", "😀", "7"];
    let styles = [
        Bold,
        Italic,
        Underline,
        Strikethrough,
        Code,
        Quote,
        Pre,
        Link("https://a.example/?b=1&c=2"),
        Link("tg://resolve?domain=b"),
    ];
    for _ in 0..2_000 {
        let mut text = String::from("a");
        for _ in 0..below(15) {
            text.push_str(pieces[below(pieces.len())]);
        }
        text.push('z');
        let marks: Vec<_> = (0..1 + below(7))
            .map(|_| {
                let start = below(16) as isize;
                let style = styles[below(styles.len())];
                (start..start + below(10) as isize, style)
            })
            .collect();
        let result = copy(&text, &marks);
        assert!(result.rtf.bytes().all(|unit| unit < 0x7F));
        let (mut depth, mut escaped) = (0i32, false);
        for unit in result.rtf.bytes() {
            match unit {
                _ if escaped => escaped = false,
                b'\\' => escaped = true,
                b'{' => depth += 1,
                b'}' => depth -= 1,
                _ => {}
            }
            assert!(depth >= 0, "{text:?}");
        }
        assert_eq!(depth, 0, "{text:?}");
        let markup = html(&result);
        let mut open = Vec::new();
        for part in markup.split('<').skip(1).filter(|part| !part.starts_with("br>")) {
            let name = part.split('>').next().unwrap().split(' ').next().unwrap();
            match name.strip_prefix('/') {
                Some(closed) => assert_eq!(open.pop(), Some(closed), "{text:?}"),
                None => open.push(name),
            }
        }
        assert!(open.is_empty(), "{text:?}");
    }
}
