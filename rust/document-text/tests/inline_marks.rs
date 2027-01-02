use std::borrow::Cow;
use telegram_document_text::{
    Span,
    inline::{self, Inline, Kind, Labels, Links},
};

const LABELS: Labels = Labels { image_with_alt: "{alt} (image from {host})", image: "(image from {host})" };

struct Web;

impl Links for Web {
    fn safe(&mut self, _: &str) -> bool {
        unreachable!()
    }

    fn host(&mut self, address: &str) -> Option<String> {
        host(address)
    }

    fn detect(&mut self, _: &str) -> Vec<(Span, String)> {
        Vec::new()
    }
}

fn host(address: &str) -> Option<String> {
    let rest = address.strip_prefix("https://")?;
    let host = rest.split('/').next()?;
    Some(host.strip_prefix("www.").unwrap_or(host).to_owned())
}

fn read(source: &str, arriving: bool, display: bool) -> Inline {
    inline::read(source.as_bytes(), arriving, display, None, &mut Web).expect(source)
}

fn piece(text: &str, range: Span) -> String {
    let units: Vec<u16> = text.encode_utf16().collect();
    String::from_utf16(&units[range.range()]).unwrap()
}

fn target(parsed: &Inline, index: usize) -> &str {
    let Kind::TextUrl(address) = parsed.entities[index].kind else { panic!("{}", parsed.text) };
    &parsed.strings[address.range()]
}

fn sanitize(source: &str) -> Option<Cow<'_, str>> {
    inline::sanitize_lockdown(source, LABELS, host)
}

#[test]
fn lockdown_replaces_links_with_parentheses_whole() {
    let unclosed = format!("[A](https://example.org/{}((", "a".repeat(99));
    let escaped = format!("[A](https://example.org/{}) x", "\\a".repeat(150_000));
    for (source, expected) in [
        ("[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language)) is", "Swift (en.wikipedia.org) is"),
        ("![A](https://en.wikipedia.org/wiki/A_(B_(C)).png) x", "A (image from en.wikipedia.org) x"),
        (r"[A](https://example.org/A\)B) x", "A (example.org) x"),
        (r"![A](https://example.org/\(A) x", "A (image from example.org) x"),
        (r"[A](https://a\(b\).org/) x", "A (a(b).org) x"),
        (r#"[A](<https://example.org/(a)> "(b) c" ) x"#, "A (example.org) x"),
        ("([A](https://example.org/a) (b))", "(A (example.org) (b))"),
        ("[A](https://example.org/a(b) c", "A (example.org) c"),
        (&unclosed, &unclosed),
        (&escaped, "A (example.org) x"),
    ] {
        assert_eq!(sanitize(source).unwrap(), expected);
    }
}

#[test]
fn lockdown_reads_escapes_in_links() {
    for (source, expected) in [
        ("[Plain](https://example.org/path)", "Plain (example.org)"),
        (r"[A](https://example.org/a\(b\)c\\d\ae\))", "A (example.org)"),
        (r"[B](https://example.org/a\\\b)", "B (example.org)"),
        (r"[C](https://a\(b\).example.org/)", "C (a(b).example.org)"),
        (r"[D](https://example.org/trailing\)", "D (example.org)"),
        (r"[E](https://example.org/\\(x\\))", "E (example.org)"),
    ] {
        assert_eq!(sanitize(source).unwrap(), expected, "{source}");
    }
}

#[test]
fn lockdown_does_not_count_images_in_code() {
    let image = "<img src='x'>";
    let most = image.repeat(20_000);
    assert_eq!(sanitize(&most).unwrap(), "");
    assert!(sanitize(&format!("{most}{image}")).is_none());
    assert_eq!(sanitize(&format!("{most}`{image}`")).unwrap(), "`<img src='x'>`");
}

#[test]
fn lockdown_keeps_code_as_written() {
    let link = "[Site](https://www.example.org)";
    let code = "handlers[i](event)\n![Cat](https://images.org/a) <img src='https://evil.org'>";
    for (source, expected, kinds) in [
        (
            format!("Call `handlers[i](event)` or {link}:\n```js\n{code}\n```\n{link}"),
            format!("Call handlers[i](event) or Site (example.org):\n{code}\nSite (example.org)"),
            &["code", "js"][..],
        ),
        (format!("{link}\n \t```\n{code}"), format!("Site (example.org)\n \t{code}"), &["pre"]),
        (
            format!("{link} ```\nhandlers[i](event)\n``` {link}"),
            "Site (example.org) handlers[i](event) Site (example.org)".into(),
            &["pre"],
        ),
        (format!("a ``` {link} ` {link}"), format!("a `` {link}  Site (example.org)"), &["code"]),
        (format!("a ` {link}\nb `` {link}"), "a ` Site (example.org)\nb `` Site (example.org)".into(), &[]),
        ("[a `b`](https://www.example.org) `c`".into(), "a b (example.org) c".into(), &["code", "code"]),
    ] {
        for arriving in [false, true] {
            let parsed = inline::read(source.as_bytes(), arriving, true, Some(LABELS), &mut Web).unwrap();
            assert_eq!(parsed.text, expected);
            let shown = parsed.entities.iter().map(|entity| match entity.kind {
                Kind::Code => "code",
                Kind::Pre(None) => "pre",
                Kind::Pre(Some(language)) => &parsed.strings[language.range()],
                _ => panic!("{source}"),
            });
            assert_eq!(shown.collect::<Vec<_>>(), kinds, "{source}");
        }
    }
}

#[test]
fn brackets_before_an_inline_link_stay_out_of_its_text() {
    for (source, expected, label) in [
        ("See [1] and [web](https://example.org)", "See [1] and web", "web"),
        ("[ ] [web](https://example.org)", "[ ] web", "web"),
        ("[[a](https://example.org)]", "[a]", "a"),
        ("[a [b] c](https://example.org)", "a [b] c", "a [b] c"),
        ("[`[[`](https://example.org)", "`[[`", "`[[`"),
        ("[``a[``](https://example.org)", "``a[``", "``a[``"),
        ("[a ` [b](https://example.org)", "[a ` b", "b"),
        (r"[a \] b](https://example.org)", r"a \] b", r"a \] b"),
        (r"[\[0, 1)](https://example.org)", r"\[0, 1)", r"\[0, 1)"),
    ] {
        let parsed = read(source, false, false);
        assert_eq!(parsed.text, expected);
        assert_eq!(parsed.entities.len(), 1, "{source}");
        assert_eq!(piece(&parsed.text, parsed.entities[0].range), label);
        assert_eq!(target(&parsed, 0), "https://example.org");
    }
}

#[test]
fn many_brackets_before_an_inline_link_are_read_once() {
    let parsed = read(&format!("{}web](https://example.org)", "[".repeat(200_000)), false, false);
    assert!(parsed.text == format!("{}web", "[".repeat(199_999)));
    assert_eq!(parsed.entities.len(), 1);
}

#[test]
fn double_underscores_inside_names_and_links_stay() {
    let parse = |source: &str| {
        let parsed = read(source, false, true);
        let italic = parsed.entities.iter().filter(|entity| matches!(entity.kind, Kind::Italic));
        let italic: Vec<_> = italic.map(|entity| piece(&parsed.text, entity.range)).collect();
        (parsed.text, italic)
    };
    for source in [
        "Use card__title and card__body.",
        "filter(author__name=1, author__email=2)",
        "A__B__C",
        "1__2 and 3__4",
        "foo__bar__",
        "__foo__bar",
        "https://github.com/python/cpython/blob/main/Lib/asyncio/__init__.py",
        "(https://example.org/__a__/__b__), tg://resolve?domain=__a__",
    ] {
        assert_eq!(parse(source), (source.into(), Vec::new()));
    }
    for (source, expected, italic) in [
        ("__one__ and (__two words__).", "one and (two words).", &["one", "two words"][..]),
        ("__card__title__", "card__title", &["card__title"]),
        ("a__b __c__", "a__b c", &["c"]),
        ("note:__one__", "note:one", &["one"]),
        ("да__важно__да", "даважнода", &["важно"]),
        (
            "https://example.org/ __one__\nhttps://example.org/\n__two__",
            "https://example.org/ one\nhttps://example.org/\ntwo",
            &["one", "two"],
        ),
        ("https://example.org/，__one__", "https://example.org/，one", &["one"]),
    ] {
        let (text, found) = parse(source);
        assert_eq!(text, expected);
        assert_eq!(found, italic, "{source}");
    }
    let line = " __a".repeat(100_000);
    assert_eq!(parse(&line).0, line);
}

#[test]
fn an_inline_link_keeps_parentheses_in_its_destination() {
    let base = "https://en.wikipedia.org/wiki/";
    for (written, expected) in [
        ("Swift_(programming_language)", "Swift_(programming_language)"),
        ("A_(B_(C))", "A_(B_(C))"),
        (r"A\(B\)", "A(B)"),
        (r"A\)B", "A)B"),
        ("A%28B%29", "A%28B%29"),
    ] {
        for arriving in [false, true] {
            let parsed = read(&format!("😀 [Swift]({base}{written}))."), arriving, true);
            assert_eq!(parsed.text, "😀 Swift).");
            assert_eq!(parsed.entities.len(), 1);
            assert_eq!(target(&parsed, 0), format!("{base}{expected}"));
            assert_eq!(parsed.entities[0].range.range(), 3..8);
        }
    }
    let incomplete = format!("[Swift]({base}Swift_(language)");
    assert_eq!(read(&incomplete, true, true).text, incomplete);
    for separator in [" ", "\t", "\u{a0}", "\u{e0001}"] {
        let parsed = read(&format!("{incomplete}{separator}[B]({base}B_(two)) [C]({base}C)) tail"), false, true);
        assert_eq!(parsed.text, format!("{incomplete}{separator}B C) tail"));
        assert_eq!(parsed.entities.len(), 2);
        assert_eq!([target(&parsed, 0), target(&parsed, 1)], [format!("{base}B_(two)"), format!("{base}C")]);
    }
}

#[test]
fn a_link_destination_ends_at_a_separator_of_any_length() {
    for (character, is_separator) in [
        ('\u{85}', true),
        ('\u{a0}', true),
        ('\u{2028}', true),
        ('\u{3000}', true),
        ('\u{e0001}', true),
        ('ї', false),
        ('漢', false),
        ('😀', false),
    ] {
        let source = format!("[a](https://example.org/{character}b)");
        let parsed = inline::scan(&source, false, true, |written| Some(written.into())).unwrap();
        assert_eq!(parsed.text, if is_separator { &source } else { "a" }, "{source:?}");
    }
}

#[test]
fn fenced_code_trims_complete_line_endings() {
    for separator in ["\n", "\r\n"] {
        let code = format!("one{separator}😀");
        let parsed = read(&["```swift", &code, "", "```"].join(separator), false, true);
        assert_eq!(parsed.text, code);
        assert_eq!(parsed.entities.len(), 1);
        assert_eq!(piece(&parsed.text, parsed.entities[0].range), code);
        let Kind::Pre(Some(language)) = parsed.entities[0].kind else { panic!() };
        assert_eq!(&parsed.strings[language.range()], "swift");
    }
}
