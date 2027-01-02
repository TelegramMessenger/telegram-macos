use telegram_host_names::to_ascii;

#[test]
fn a_name_is_written_in_ascii() {
    for (name, host) in [
        ("Bücher.example", "xn--bcher-kva.example"),
        ("straße.de", "xn--strae-oqa.de"),
        ("пример。рф", "xn--e1afmkfd.xn--p1ai"),
        ("xn--e1afmkfd.xn--p1ai", "xn--e1afmkfd.xn--p1ai"),
        ("XN--E1AFMKFD.рф.", "xn--e1afmkfd.xn--p1ai."),
        ("e\u{301}\u{AD}.org", "xn--9ca.org"),
        ("Telegram.ORG", "telegram.org"),
    ] {
        assert_eq!(to_ascii(name).as_deref(), Some(host));
    }
}

#[test]
fn a_name_that_leads_nowhere_is_refused() {
    for name in [
        "",
        "a..é",
        "-é",
        "é-",
        "éa--b",
        "😀--é",
        "\u{301}a",
        "\u{378}",
        "a\u{200D}é",
        "xn--",
        "xn--é",
        "xn--\u{1E9E}\u{200B}1-\u{FB01}\u{FB01}",
        "xn--80akhbyknj4f-",
        "xn--99999999",
        "אa",
        "1א",
        "\u{E000}",
    ] {
        assert_eq!(to_ascii(name), None, "{name:?}");
    }
}

#[test]
fn a_name_and_its_labels_have_a_length() {
    let label = |count: usize| "a".repeat(count) + "é";
    let start = format!("{0}.{0}.{0}.", label(55));
    let longest = |name: &dyn Fn(usize) -> String| (1..100).map_while(|count| to_ascii(&name(count))).last();
    assert_eq!(longest(&label).map(|host| host.len()), Some(63));
    assert_eq!(longest(&|count| start.clone() + &"a".repeat(count)).map(|host| host.len()), Some(253));
    assert!(to_ascii(&"é".repeat(2049)).is_none() && to_ascii(&"é.".repeat(1 << 20)).is_none());
    assert!(to_ascii(&"a.".repeat(1 << 20)).is_none() && to_ascii(&"\u{AD}".repeat(1 << 20)).is_none());
}

#[test]
fn a_wide_delimiter_does_not_become_a_real_one() {
    // A URL typed on a Japanese keyboard keeps its full-width signs: they must not become the delimiters of a host.
    for name in [
        "ｅｘａｍｐｌｅ．ｃｏｍ／ｐａｔｈ",
        "ｅｘａｍｐｌｅ．ｃｏｍ：８０８０",
        "ａ＠ｅｖｉｌ．ｃｏｍ",
        "ｅｘａｍｐｌｅ．ｃｏｍ？ｑ",
        "ｅｘａｍｐｌｅ．ｃｏｍ＃ｆ",
        "ｅｘａｍｐｌｅ．ｃｏｍ＼ａ",
        "\u{2100}.com",
        "か\u{309B}.jp",
        "a\u{FE70}.com",
    ] {
        assert_eq!(to_ascii(name), None, "{name:?}");
    }
    assert_eq!(to_ascii("ｅｘａｍｐｌｅ．ｃｏｍ").as_deref(), Some("example.com"));
    assert_eq!(to_ascii("ｅｘａｍｐｌｅ＿ｎｅｔ。ｃｏｍ").as_deref(), Some("example_net.com"));
}

#[test]
fn ascii_spaces_and_controls_match_baseline_direction_rules() {
    for (name, expected) in [
        ("a b.com", Some("a b.com")),
        (" ", Some(" ")),
        ("a\tb.com", Some("a\tb.com")),
        ("a\nb.com", Some("a\nb.com")),
        ("a\u{1}b.com", Some("a\u{1}b.com")),
        ("example.com ", Some("example.com ")),
        ("A B.COM", Some("a b.com")),
        ("xn--e1afmkfd.a b", Some("xn--e1afmkfd.a b")),
        ("xn--bcher-kva.a b", Some("xn--bcher-kva.a b")),
        ("a b.xn--e1afmkfd", Some("a b.xn--e1afmkfd")),
        ("a b.c\u{00e9}m", Some("a b.xn--cm-bja")),
        ("a b.xn--mgbh0fb", None),
        ("xn--mgbh0fb.a b", None),
    ] {
        assert_eq!(to_ascii(name).as_deref(), expected, "{name:?}");
    }
}
