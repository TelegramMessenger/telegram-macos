mod common;
use common::{Case, Random, compare};
use std::fmt::Write;
use telegram_document_text::{
    Span,
    inline::{self, Kind, Labels, Links},
};

struct System;
impl Links for System {
    fn host(&mut self, url: &str) -> Option<String> {
        let (_, rest) = url.split_once("://").filter(|(scheme, _)| matches!(*scheme, "http" | "https"))?;
        let host = rest.split(['/', '?', '#']).next()?;
        if host.is_empty() || host.chars().any(char::is_control) {
            return None;
        }
        Some(host.strip_prefix("www.").unwrap_or(host).replace("%C3%A9", "é"))
    }

    fn safe(&mut self, url: &str) -> bool {
        url == "https://%C3%A9.com/x"
            || url.starts_with("https://example.org/")
            || url.starts_with("https://www.a.test/")
    }

    fn detect(&mut self, text: &str) -> Vec<(Span, String)> {
        let Some(i) = text.find("auto.test") else { return Vec::new() };
        let start = text[..i].encode_utf16().count();
        vec![((start..start + 9).into(), "tg://user?id=42".into())]
    }
}

fn answer(mode: &str, input: &[u8]) -> Vec<u8> {
    let mut flags = mode.split(':').skip(1).map(|v| v == "1");
    let arriving = flags.next().unwrap();
    let display = flags.next().unwrap();
    let labels =
        flags.next().unwrap().then_some(Labels { image_with_alt: "[{alt} from {host}]", image: "[image from {host}]" });
    let Some(doc) = inline::read(input, arriving, display, labels, &mut System) else { return vec![b'-'] };
    let mut out = format!("{} {} {}", u8::from(doc.wants_page), doc.text.len(), doc.text);
    for e in doc.entities {
        write!(out, "\n{} {} ", e.range.start, e.range.end).unwrap();
        let kind = match e.kind {
            Kind::Bold => "B",
            Kind::Italic => "I",
            Kind::Code => "C",
            Kind::Strikethrough => "S",
            Kind::Spoiler => "H",
            Kind::BlockQuote => "Q",
            Kind::Pre(None) => "P",
            Kind::Pre(Some(span)) => {
                out.push('P');
                &doc.strings[span.range()]
            }
            Kind::TextUrl(span) => {
                out.push('U');
                &doc.strings[span.range()]
            }
        };
        out.push_str(kind)
    }
    out.into_bytes()
}

#[test]
fn messages_match_swift() {
    let mut cases: Vec<Case> = Vec::new();
    let modes = &["inline:0:1:0", "inline:1:1:0", "inline:0:0:0", "inline:0:1:1", "inline:1:1:1"];
    for sample in [
        "# Title\n> quote\n```rs\nx\r\n```\n😀**bold**__text__~~s~~||hide||",
        "`https://a.com`[a](tg://chat?id=8589934593&message=4)[q](tg://user?id=42)",
        "[x [y](https://a.test/p(q))](https://b.test) [z](tg://chat?id=4294967297)",
        "[`]` a\\[](_)[x](https://example.org/a\\(b\\)) [l](file:///a)",
        "![ a ](https://www.a.test/a(b(c)) \"title\")<IMG width='1'>`<img>`",
        "![x](<https://a.test>)![](bad) [e\u{301}.com](https://%C3%A9.com/x)",
        "a | b\n:---|---:\n- a\n1. b\n\\(x\\) $a_1$",
        "auto.test",
        "a auto.test b",
        "[a](auto.test",
        "**auto.test**",
        "abc\n  ``",
        "```\nclose",
        "```\n![skip](https://a.test)\n```\n[link](https://a.test)",
        "a\u{fffc}b",
    ] {
        for mode in modes {
            for end in 0..=sample.len() {
                cases.push((mode.to_string(), sample.as_bytes()[..end].to_vec()))
            }
        }
        for le in [false, true] {
            let bytes = std::iter::once(0xfeff)
                .chain(sample.encode_utf16())
                .flat_map(|u| if le { u.to_le_bytes() } else { u.to_be_bytes() })
                .collect();
            cases.push(("inline:1:1:1".into(), bytes));
        }
    }
    let atoms = &[
        "©",
        "я",
        "😀",
        "字",
        "a",
        "b",
        " ",
        "\n",
        "\r\n",
        "\t",
        "# ",
        "> ",
        "- a\n",
        "1. b\n",
        "**",
        "__",
        "~~",
        "||",
        "`",
        "```",
        "[",
        "]",
        "(",
        ")",
        "\\",
        "[x](",
        "[y](bad)",
        "[a](tg://user?id=1)",
        "[more](https://example.org/)",
        "![alt](https://www.a.test/a)",
        "![](",
        "<IMG>",
        "<img src=x>",
        "`<img>`",
        "[a](https://a.test/b(c))",
        "```x\nz\n```",
        "$x^2$",
        "\\(q\\)",
        "$$",
        "|---|---|\n",
        "auto.test",
    ];
    let mut random = Random::new(0x49a15);
    for _ in 0..4000 {
        let mode = random.pick(modes);
        let n = random.below(25);
        let mut bytes = (0..n).map(|_| random.pick(atoms)).collect::<String>().into_bytes();
        if !bytes.is_empty() && random.below(9) == 0 {
            let index = random.below(bytes.len());
            bytes[index] = random.below(256) as u8
        }
        cases.push((mode.to_owned(), bytes));
    }
    compare("inline", &cases, answer)
}

#[test]
fn limits_match_swift() {
    let mut cases = Vec::new();
    for offset in [-1, 0, 1] {
        let n = (20000 + offset) as usize;
        cases.push(("inline:0:1:1".into(), "<img>".repeat(n).into_bytes()));
        cases.push(("inline:0:1:0".into(), "**a** ".repeat(n).into_bytes()));
        cases.push(("inline:0:1:0".into(), format!("```{}\nx\n```", "y".repeat((256 + offset) as usize)).into_bytes()));
        cases.push(("inline:0:1:1".into(), vec![b'a'; (400000 + offset) as usize]));
        cases.push((
            "inline:0:1:1".into(),
            format!("![a](https://a.test/{})", r"\(".repeat((99 + offset) as usize)).into_bytes(),
        ));
    }
    compare("inline-limits", &cases, answer)
}

#[test]
fn ideographs_do_not_open_a_numbered_list() {
    assert!(!inline::wants_page("一. first\n二) second"));
    assert!(inline::wants_page("１. first\n２) second"));
}

#[test]
fn roman_numerals_do_not_open_a_numbered_list() {
    assert!(!inline::wants_page("Ⅰ. first\nⅡ) second"));
    assert!(inline::wants_page("١. first\n٢) second"));
}

#[test]
fn fractions_do_not_count_as_a_second_list_item() {
    assert!(!inline::wants_page("1. first\n½) second"));
    assert!(inline::wants_page("1. first\n2) second"));
}

#[test]
fn lockdown_rewrites_images_and_links_in_order() {
    let labels = Labels { image_with_alt: "{alt} (image from {host})", image: "(image from {host})" };
    for (input, expected) in [
        (
            "[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)",
            "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe",
        ),
        (
            "![  Cat\t](https://images.org/a) ![  ](https://images.org/b)",
            "Cat (image from images.org) (image from images.org)",
        ),
        ("![{host}](https://a.org) ![ alt ](file:///tmp/a) ![](file:///tmp/b)", "{host} (image from a.org) alt "),
        ("[A.ORG](https://a.org/a_(b)) [b](<https://b.org/x> \"title\")", "A.ORG b (b.org)"),
        ("<IMG alt='x'><image><img2> [a](https://a.org", "<image><img2> [a](https://a.org"),
        ("<img\u{200b}><img\u{200d}><img\u{feff}><img >", "<img\u{200b}><img\u{200d}><img\u{feff}>"),
        ("`<img> ![](http://x) [a](http://x)`", "`<img> ![](http://x) [a](http://x)`"),
        ("  ```\n<img> ![](http://x) [a](http://x)", "  ```\n<img> ![](http://x) [a](http://x)"),
        ("```[a](http://x)```[b](http://y)", "```[a](http://x)```b (y)"),
    ] {
        assert_eq!(inline::sanitize_lockdown(input, labels, |url| System.host(url)).unwrap(), expected, "{input}");
    }
    let input = r"[a](https://example.org/a\(b\)\\c)";
    assert_eq!(
        inline::sanitize_lockdown(input, labels, |url| {
            assert_eq!(url, r"https://example.org/a(b)\c");
            Some("example.org".into())
        })
        .unwrap(),
        "a (example.org)"
    );
}

#[test]
fn lockdown_shows_a_host_that_ends_or_starts_inside_a_character() {
    let labels = Labels { image_with_alt: "", image: "" };
    for label in ["a.org\u{200d}", "a.org\u{903}", "a.org\u{e33}", "\u{600}a.org", "\u{11a3a}a.org"] {
        let input = format!("[{label}](https://a.org/p)");
        let shown = inline::sanitize_lockdown(&input, labels, |url| System.host(url)).unwrap();
        assert_eq!(shown, format!("{label} (a.org)"));
    }
}

#[test]
fn lockdown_stops_at_two_levels_of_parentheses() {
    let labels = Labels { image_with_alt: "", image: "" };
    let sanitize = |text: &str| inline::sanitize_lockdown(text, labels, |url| System.host(url)).unwrap().into_owned();
    assert_eq!(sanitize("[a](https://a.org/(b(c)))"), "a (a.org)");
    assert_eq!(sanitize("[a](https://a.org/(b(c(d))))"), "a (a.org))))");
}

#[test]
fn lockdown_bounds_labels_input_output_and_matches() {
    let template = "x".repeat(4096);
    let labels = Labels { image_with_alt: &template, image: "" };
    let sanitize = |text: &str| inline::sanitize_lockdown(text, labels, |url| System.host(url)).map(|s| s.into_owned());
    assert_eq!(sanitize(&"<img>".repeat(20_000)).unwrap(), "");
    assert!(sanitize(&"<img>".repeat(20_001)).is_none());
    assert!(sanitize(&"😀".repeat(200_000)).is_some());
    assert!(sanitize(&"😀".repeat(200_001)).is_none());
    assert!(sanitize(&"![a](https://example.org) ".repeat(100)).is_none());
    assert!(sanitize(&format!("![a](https://example.org){}", "a".repeat(399_000))).is_none());
    for labels in
        [Labels { image: &"x".repeat(4097), ..labels }, Labels { image_with_alt: &"é".repeat(2049), ..labels }]
    {
        assert!(inline::sanitize_lockdown("", labels, |_| None).is_none());
    }
}

#[test]
fn host_match_uses_per_scalar_lowercasing() {
    let labels = Labels { image_with_alt: "[{alt} from {host}]", image: "[image from {host}]" };
    let doc = inline::read("[x.ΟΣ](https://x.οσ/)".as_bytes(), false, true, Some(labels), &mut System).unwrap();
    assert_eq!(doc.text, "x.ΟΣ");
}

#[test]
fn marks_and_scheme_prefixes_need_whole_characters() {
    assert!(!inline::wants_page("$$\u{200d}"));
    assert!(inline::wants_page("\u{600}$$$"));
    assert!(!inline::wants_page("|\u{200d}\n---|---"));
    let input = "`https://\u{301}a`\n```a \u{301}\nx\n```";
    let doc = inline::read(input.as_bytes(), false, true, None, &mut System).unwrap();
    assert_eq!(doc.text, "https://\u{301}a\nx");
    assert!(matches!(doc.entities[0].kind, Kind::Code));
    let Kind::Pre(Some(language)) = doc.entities[1].kind else { panic!() };
    assert_eq!(&doc.strings[language.range()], "a \u{301}");
}

#[test]
fn lockdown_marks_only_links_that_cannot_close() {
    let many = "[a](".repeat(1000);
    let marked = |text: &str| {
        let masked = inline::mask_unclosed_links(text);
        assert_eq!(masked.len(), text.len());
        text.bytes()
            .zip(masked.bytes())
            .enumerate()
            .filter(|(_, (before, after))| before != after)
            .map(|(index, pair)| {
                assert_eq!(pair, (b'(', b'x'));
                index
            })
            .collect::<Vec<_>>()
    };
    for (text, expected) in [
        ("[a](b [c](d)", &[3][..]),
        ("[a](b [c](d", &[3, 9]),
        ("[a](b(c(d(e", &[3]),
        ("[a](b)", &[]),
        ("[a](\\)", &[]),
        ("[a](b \"c\")", &[]),
        ("[a](b \"c)", &[3]),
        ("[a](<b>)", &[]),
        ("[a](<b>c", &[3]),
        ("a(b", &[]),
        ("[a](\\(\\(\\(\\>b)", &[]),
        ("[a](((\\>b)", &[]),
        ("[a]((((\\>b)", &[3]),
    ] {
        assert_eq!(marked(text), expected, "{text}");
    }
    assert_eq!(marked(&many).len(), 1000);
}

#[test]
fn page_triggers_for_headings_lists_formulas_and_tables() {
    assert!(!inline::wants_page(&"plain text line without markdown triggers\n".repeat(500)));
    for (text, expected) in [
        ("# Heading", true),
        ("###### Heading", true),
        ("#nospace", false),
        ("#\tTab", false),
        ("#  TwoSpaces", false),
        ("# ", false),
        ("####### TooDeep", false),
        ("- only one", false),
        ("- first\n* second", true),
        ("  + first\n12) second", true),
        ("1. first\n2. second", true),
        ("1.nospace\n-  double", false),
        ("- outside\n```\n- inside\n- inside2\n```", false),
        ("$$\nx^2\n$$", true),
        ("  \\[x + 1\\]", true),
        ("a | b\n--- | ---", true),
        ("| a | b |\n| :--- | ---: |", true),
        ("no pipe\n--- | ---", false),
        ("a | b\n-- | --", false),
        ("```\na | b\n```\n--- | ---", false),
        ("a | b\n```\nc\n```\n--- | ---", true),
    ] {
        assert_eq!(inline::wants_page(text), expected, "{text:?}");
    }
}

#[test]
fn page_triggers_preserve_line_breaks_and_character_boundaries() {
    for (text, expected) in [
        ("Text\n\n# Heading\n", true),
        ("Text\r\n\n# Heading", true),
        ("Text\r\n# Heading", false),
        ("a | b\r\n--- | ---", false),
        ("- one\n- two", true),
        ("- one\r\n- two", false),
        ("a |\u{301} b\n--- | ---", false),
        ("- one\n\u{a0}```\n- two\n ```", false),
        ("Один\n\u{3000}- два\n٣. три", true),
        ("\n# Heading", true),
        ("a | b\n\n--- | ---", false),
        ("a | b\nтекст\n--- | ---", false),
        ("```\n$$x$$\n# Heading\n```", false),
        ("```\n# Heading\n```\n\u{b}# Heading\nтекст $x^2$", true),
        ("\t \u{b}- one\n\u{c}+ two", true),
        ("", false),
    ] {
        assert_eq!(inline::wants_page(text), expected, "{text:?}");
    }
    assert!(inline::wants_page(&("plain text\n".repeat(500) + "$$x$$")));
}

fn matches_formula(text: &str) -> bool {
    let text: Vec<char> = text.chars().collect();
    let before = |index: usize, marks: &[char]| index > 0 && marks.contains(&text[index - 1]);
    let is_line_end = |letter: &char| matches!(letter, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
    let is_mark = |pair: &[char]| {
        matches!(pair[0], '^' | '_' | '{' | '}')
            || pair[0] == '\\' && pair.get(1).is_some_and(char::is_ascii_alphabetic)
    };
    (0..text.len()).any(|start| {
        let rest = &text[start + 1..];
        if text[start] == '\\' && rest.first() == Some(&'(') && !before(start, &['\\']) {
            let line = rest[1..].split(is_line_end).next().unwrap();
            return line.windows(2).skip(1).any(|pair| pair == ['\\', ')']);
        }
        let Some(length) = rest.iter().position(|&letter| letter == '$') else { return false };
        let (formula, after) = rest.split_at(length);
        text[start] == '$'
            && !before(start, &['\\', '$'])
            && after.get(1) != Some(&'$')
            && formula.first().is_some_and(|letter| !letter.is_whitespace())
            && formula.last().is_some_and(|letter| !letter.is_whitespace())
            && (0..length).any(|index| is_mark(&formula[index..]))
    })
}

#[test]
fn formulas_are_found_where_the_two_patterns_match() {
    let shared =
        " ¦\t¦\n¦\r¦\r\n¦a¦1¦x^2¦\\¦`¦é¦\u{301}¦\u{FE0F}¦\u{A0}¦\u{2028}¦\u{2029}¦\u{85}¦👨‍👩‍👧¦🙂¦٣¦ß¦\0¦\u{200D}";
    let marks = [
        "<¦</¦<a¦</a>¦<br/>¦<a-¦>¦>¦:¦-¦_¦\u{E33}¦\u{600}¦\u{AD}¦‿",
        "\\(¦\\)¦\\(¦\\)¦$¦$¦$¦_¦{¦``",
        "$$¦$$\n¦\\[¦\\[\n¦\\]¦\\]\n¦\n¦\n",
        "|¦---|¦|---¦:---¦----:|¦--¦:¦ ",
        "[a](¦![b](¦](¦(¦)¦)¦\\>¦\\)¦\\(¦<¦>¦\"¦ \"t\"¦http://a.b¦```",
    ];
    let shared: Vec<_> = shared.split('¦').collect();
    let mut random = Random::new(2994);
    let mut found = 0;
    let mut check = |text: &str| {
        let expected = matches_formula(text);
        assert_eq!(inline::has_formula(text), expected, "{text:?}");
        found += usize::from(expected);
    };
    for index in 0..30_000 {
        let mut parts: Vec<_> = marks[index % marks.len()].split('¦').collect();
        for _ in 0..random.below(5) {
            parts.push(random.pick(&shared));
        }
        let count = 1 + random.below(if index % 50 < 5 { 200 } else { 12 });
        check(&(0..count).map(|_| random.pick(&parts)).collect::<String>());
    }
    let document = "# Title\n\nText with $x^2$, \\(y\\) and <b>bold</b>.\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n$$\n\\sum x\n$$\n\n\\[\n  a = b\n\\]\n\n```\n$$\n```\n[A](https://a.org/(b) \"c\") ![](http://d.org)\n";
    for end in ["\n", "\r\n", "\r"] {
        let mut letters: Vec<char> = document.replace('\n', end).chars().collect();
        for _ in 0..200 {
            check(&letters.iter().collect::<String>());
            let (first, second) = (random.below(letters.len()), random.below(letters.len()));
            letters.swap(first, second);
        }
    }
    for length in 250..=260 {
        check(&format!("\\(\\(🙂\\({}\\) ${}$", "x".repeat(length), "y".repeat(length)));
    }
    for part in ["\\(", "$_", "$a ", "\\(a", "$$", "\\\\(", "\\)\\("] {
        check(&part.repeat(2_000));
    }
    assert!(found > 1_000, "{found}");
}
