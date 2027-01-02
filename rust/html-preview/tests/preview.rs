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
fn quote_inside_an_unquoted_value_does_not_hide_the_tag() {
    for html in
        ["<a href=https://en.wikipedia.org/wiki/It's>film</a>", "<img alt=don't><i x=5\">film</i>", "<i don't>film</i>"]
    {
        assert!(has_markup(html.as_bytes()), "{html}");
        assert_eq!(summarize(html.as_bytes()).text, "film", "{html}");
    }
    assert_eq!(summarize(b"<a title = 'x>y'>film</a>").text, "film");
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

#[test]
fn accented_latin_letters_by_name_are_decoded() {
    for (html, text) in [
        ("M&uuml;nchen, Stra&szlig;e, &Auml;rger", "M\u{fc}nchen, Stra\u{df}e, \u{c4}rger"),
        ("Caf&eacute; d&eacute;j&agrave; vu, gar&ccedil;on", "Caf\u{e9} d\u{e9}j\u{e0} vu, gar\u{e7}on"),
        ("Espa&ntilde;a, &Oslash;re, &THORN;&yuml;", "Espa\u{f1}a, \u{d8}re, \u{de}\u{ff}"),
        ("&OElig;uvre, s&oelig;ur, 2&times;3&divide;1", "\u{152}uvre, s\u{153}ur, 2\u{d7}3\u{f7}1"),
        ("&EAcute; &eacute", "&EAcute; &eacute"),
    ] {
        assert_eq!(summarize(html.as_bytes()).text, text, "{html:?}");
    }
}

#[test]
fn boundary_offsets_preserve_exact_results() {
    for pad in 0..=17 {
        let prefix = "a".repeat(pad);
        let double_space = format!("{prefix}  tail");
        let want_double = if pad == 0 { "tail".to_owned() } else { format!("{prefix} tail") };
        assert_eq!(summarize(double_space.as_bytes()).text, want_double, "pad={pad}");
        let trailing_space = format!("{prefix} ");
        assert_eq!(summarize(trailing_space.as_bytes()).text, prefix, "trailing pad={pad}");
        let amp = format!("{prefix}&amp;b");
        assert_eq!(summarize(amp.as_bytes()).text, format!("{prefix}&b"), "amp pad={pad}");
        let cyr_double = format!("{prefix}Привет  мир");
        assert_eq!(summarize(cyr_double.as_bytes()).text, format!("{prefix}Привет мир"), "cyr pad={pad}");
        let cyr_space_ascii = format!("{prefix}Привет x y");
        assert_eq!(summarize(cyr_space_ascii.as_bytes()).text, format!("{prefix}Привет x y"), "cyr ascii pad={pad}");
        let tag = format!("{prefix}<b>x</b>");
        assert!(has_markup(tag.as_bytes()), "tag pad={pad}");
        let want_tag = if pad == 0 { "x".to_owned() } else { format!("{prefix} x") };
        assert_eq!(summarize(tag.as_bytes()).text, want_tag, "tag sum pad={pad}");
        let comment = format!("{prefix}<!--a---b--c-->d");
        assert!(has_markup(comment.as_bytes()), "comment pad={pad}");
        let want_comment = if pad == 0 { "d".to_owned() } else { format!("{prefix} d") };
        assert_eq!(summarize(comment.as_bytes()).text, want_comment, "comment sum pad={pad}");
        let unclosed_comment = format!("{prefix}<!--a->b--c");
        assert!(!has_markup(unclosed_comment.as_bytes()), "unclosed comment pad={pad}");
    }
    let named = [
        ("nbsp", " "),
        ("lt", "<"),
        ("gt", ">"),
        ("quot", "\""),
        ("amp", "&"),
        ("apos", "'"),
        ("LT", "<"),
        ("GT", ">"),
        ("QUOT", "\""),
        ("AMP", "&"),
        ("copy", "©"),
        ("COPY", "©"),
        ("reg", "®"),
        ("REG", "®"),
        ("trade", "™"),
        ("hellip", "…"),
        ("ndash", "–"),
        ("mdash", "—"),
        ("lsquo", "‘"),
        ("rsquo", "’"),
        ("sbquo", "‚"),
        ("ldquo", "“"),
        ("rdquo", "”"),
        ("bdquo", "„"),
        ("laquo", "«"),
        ("raquo", "»"),
        ("bull", "•"),
        ("middot", "·"),
        ("deg", "°"),
        ("plusmn", "±"),
        ("times", "×"),
        ("divide", "÷"),
        ("euro", "€"),
        ("pound", "£"),
        ("yen", "¥"),
        ("cent", "¢"),
        ("sect", "§"),
        ("para", "¶"),
        ("micro", "µ"),
        ("frac12", "½"),
        ("frac14", "¼"),
        ("frac34", "¾"),
        ("permil", "‰"),
        ("frasl", "⁄"),
        ("minus", "−"),
        ("prime", "′"),
        ("Prime", "″"),
        ("larr", "←"),
        ("rarr", "→"),
        ("uarr", "↑"),
        ("darr", "↓"),
        ("ensp", "\u{2002}"),
        ("emsp", "\u{2003}"),
        ("thinsp", "\u{2009}"),
        ("zwnj", "\u{200c}"),
        ("zwj", "\u{200d}"),
        ("shy", "\u{ad}"),
        ("iexcl", "¡"),
        ("iquest", "¿"),
        ("sup2", "²"),
        ("sup3", "³"),
        ("check", "✓"),
        ("hearts", "♥"),
    ];
    for (name, expected) in named {
        let html = format!("x&{name};y");
        let want = if matches!(name, "nbsp" | "ensp" | "emsp" | "thinsp") {
            "x y".to_owned()
        } else {
            format!("x{expected}y")
        };
        assert_eq!(summarize(html.as_bytes()).text, want, "{name}");
    }
    assert_eq!(summarize(b"a<script>1</script</script>b").text, "a b");
    assert_eq!(summarize(b"a<script>1</script >b").text, "a b");
    assert_eq!(summarize(b"a<style>1</style\t>b").text, "a b");
    assert_eq!(summarize("Привет\u{301}  мир \u{301}ё".as_bytes()).text, "Привет\u{301} мир ё");
    assert_eq!(summarize(b"a \x00b").text, "a \x00b");
    assert_eq!(summarize(b"a       !").text, "a !");
    assert_eq!(summarize(b"a\t\t!").text, "a !");
}
