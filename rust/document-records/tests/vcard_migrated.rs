use telegram_document_records::{Contact, FieldKind, cards, contact};

fn read(input: &[u8]) -> Contact<'static> {
    let raw = cards(input).expect("a parsed vCard");
    assert_eq!(raw.len(), 1);
    let shown = contact(input, |phone| Some(phone.to_owned())).expect("a valid contact");
    assert_eq!(raw[0], shown);
    shown.into_owned()
}

fn value<'a>(card: &'a Contact<'_>, kind: FieldKind) -> &'a str {
    card.of_kind(kind).next().expect("a field").value.as_ref()
}

fn card_fields(version: &str, lines: &[&str]) -> [String; 3] {
    let text = ["BEGIN:VCARD", &format!("VERSION:{version}")]
        .into_iter()
        .chain(lines.iter().copied())
        .chain(["TEL:1", "END:VCARD", ""])
        .collect::<Vec<_>>()
        .join("\r\n");
    let parsed = read(text.as_bytes());
    [parsed.family_name.into_owned(), parsed.given_name.into_owned(), parsed.job_title.into_owned()]
}

#[test]
fn vcard_unfolds_utf8_characters_without_accepting_invalid_bytes() {
    let prefix = "BEGIN:VCARD\r\nVERSION:4.0\r\nFN:René\r\nORG:".as_bytes();
    let suffix = b"\r\nEMAIL:rene@example.org\r\nEND:VCARD\r\n";
    let padding = "a".repeat(70);
    for (character, whitespace) in [("é", 32), ("界", 9), ("😀", 32)] {
        let bytes = character.as_bytes();
        for i in 1..bytes.len() {
            let input = [prefix, padding.as_bytes(), &bytes[..i], &[13, 10, whitespace], &bytes[i..], suffix].concat();
            let parsed = read(&input);
            assert_eq!(parsed.organization, format!("{padding}{character}"));
            assert_eq!(parsed.fields.first().unwrap().value, "rene@example.org");
        }
    }
    let invalid: &[&[u8]] = &[&[0xc3, 10, 32, 0xa9], &[0xc3, 13, 10, 0xa9], &[0xc3, 13, 10, 32, 32, 0xa9], &[0xc3, 13, 10, 9, 0xff], &[0xc0, 13, 10, 32, 0x80]];
    for bytes in invalid {
        let input = [prefix, bytes, suffix].concat();
        assert!(contact(&input, |phone| Some(phone.to_owned())).is_none());
    }
}

#[test]
fn valid_vcard_accepts_line_endings_folding_escapes_and_formatted_name() {
    let folded = b"BEGIN:VCARD\nVERSION:3.0\nN:Example;Alice;;;\nORG:A very long organi\n zation na\n\tme folded\nEMAIL:al\n ice@example.org\nTEL;TYPE=CELL:+14155552671\nEND:VCARD\n";
    let parsed = read(folded);
    assert_eq!(parsed.organization, "A very long organization name folded");
    assert_eq!(value(&parsed, FieldKind::Email), "alice@example.org");

    let escaped = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:Ex\\;ample;Al\\,ice;J\\\\;;\r\nORG:A\\;B;C\\,D\r\nTITLE:x\\\\y\\nz\r\nTEL:+1\\;ext=2\r\nADR:;;1 Main\\nFlat 2;Lon\\,don;;;U\\;K\r\nEND:VCARD\r\n";
    let parsed = read(escaped);
    assert_eq!(parsed.given_name, "Al,ice");
    assert_eq!(parsed.family_name, "Ex;ample");
    assert_eq!(parsed.middle_name, "J\\");
    assert_eq!(parsed.organization, "A;B");
    assert_eq!(parsed.job_title, "x\\y\nz");
    assert_eq!(value(&parsed, FieldKind::Phone), "+1;ext=2");
    assert_eq!(value(&parsed, FieldKind::Address), "1 Main\nFlat 2\nLon,don\nU;K");

    let formatted = b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice Example\r\nTEL:1\r\nEND:VCARD\r\n";
    let parsed = read(formatted);
    assert_eq!(parsed.given_name, "Alice");
    assert_eq!(parsed.family_name, "Example");

    let quoted = b"BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9F=D0=B5=D1=82;=D0=90=D0=BD=D0=BD=D0=B0;;;\r\nORG;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9A=D0=B0=D1=84=D0=B5=\r\n=20=D0=81=D0=BB=D0=BA=D0=B0\r\nTEL:1\r\nEND:VCARD\r\n";
    let parsed = read(quoted);
    assert_eq!(parsed.given_name, "Анна");
    assert_eq!(parsed.family_name, "Пет");
    assert_eq!(parsed.organization, "Кафе Ёлка");
}

#[test]
fn readable_text_is_not_decoded_again() {
    for version in ["2.1", "3.0", "4.0"] {
        for charset in ["", ";CHARSET=UTF-8", ";CHARSET=windows-1251", ";CHARSET=ISO-8859-1", ";CHARSET=macintosh"] {
            assert_eq!(
                card_fields(version, &[&format!("N{charset}:Иванов;Jörg;;;"), &format!("TITLE{charset}:山田 🚀")]),
                ["Иванов", "Jörg", "山田 🚀"],
                "{version}{charset}"
            );
        }
    }
}

#[test]
fn quoted_printable_uses_the_named_charset() {
    let names = [
        ("KOI8-R", "=E9=D7=C1=CE", "Иван"), ("koi8-u", "=E9=D7=C1=CE", "Иван"), ("ISO-8859-5", "=B8=D2=D0=DD", "Иван"),
        ("windows-1251", "=C8=E2=E0=ED", "Иван"), ("windows-1252", "O=92Brien", "O’Brien"), ("windows-1250", "Wa=B3=EAsa", "Wałęsa"),
        ("ISO-8859-2", "Wa=B3=EAsa", "Wałęsa"), ("ISO-8859-1", "M=FCller", "Müller"), ("ISO-8859-15", "=A4", "€"),
        ("ISO-8859-7", "=C1=E8", "Αθ"), ("windows-1253", "=C1=E8", "Αθ"), ("ISO-8859-9", "=DDz", "İz"), ("windows-1254", "=DDz", "İz"),
        ("SHIFT_JIS", "=8ER=93c", "山田"), ("EUC-JP", "=BB=B3=C5=C4", "山田"), ("EUC-JP", "A=A4=A2=A5=A2=BB=FE=F4=A4=8E=B1", "Aあア時瑤ｱ"),
        ("GB2312", "=CD=F5", "王"), ("GBK", "=CD=F5", "王"), ("GB18030", "=CD=F5", "王"),
        ("BIG5", "=A4=FD", "王"), ("EUC-KR", "=B1=E8", "김"), ("macintosh", "M=9Fller", "Müller"), ("UTF-8", "=E7=8E=8B", "王"),
    ];
    for (charset, source, name) in names {
        assert_eq!(
            card_fields("2.1", &[&format!("N;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:{source};{source};;;")]),
            [name, name, ""],
            "{charset}"
        );
    }
}

#[test]
fn quoted_printable_without_a_charset_prefers_utf8() {
    assert_eq!(
        card_fields("2.1", &["N;ENCODING=QUOTED-PRINTABLE:=D0=98=D0=B2;M=C3=BCller;;;"]),
        ["Ив", "Müller", ""]
    );
    assert_eq!(
        card_fields("2.1", &["N;ENCODING=QUOTED-PRINTABLE:M=9Fller;J=9Arg;;;"]),
        ["Müller", "Jörg", ""]
    );
}

#[test]
fn quoted_printable_line_breaks_keep_spaces_and_split_escapes() {
    let title = "TITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:";
    for (source, expected) in [
        ("Head of the=\r\n sales team", "Head of the sales team"),
        ("Head of the =\r\nsales team", "Head of the sales team"),
        ("=D0=98=\r\n =D0=B2", "И в"),
        ("=D0=98\r\n =D0=B2", "Ив"),
        ("=D0=\r\n 98=D0=B2", "Ив"),
    ] {
        assert_eq!(card_fields("2.1", &[&format!("{title}{source}")])[2], expected, "{source}");
    }
    assert_eq!(card_fields("2.1", &["TITLE;ENCODING=\r\n QUOTED-PRINTABLE:Head=\r\n of sales"])[2], "Head of sales");
    assert_eq!(card_fields("3.0", &["TITLE:a=\r\n b"])[2], "a=b");
}

#[test]
fn parameter_dot_keeps_the_property_and_empty_name_does_not_erase_formatted_name() {
    let dotted = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nX-SOCIALPROFILE;type=twitter;x-user=john.doe:https://example.org/john\r\nADR;TYPE=HOME;LABEL=\"1 Main St.\":;;1 Main St.;London;;SW1;UK\r\nTEL:1\r\nEND:VCARD\r\n";
    let parsed = read(dotted);
    assert_eq!(value(&parsed, FieldKind::Profile), "https://example.org/john");
    assert_eq!(value(&parsed, FieldKind::Address), "1 Main St.\nLondon\nSW1\nUK");

    for input in [
        b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice Example\r\nN:;;;;\r\nTEL:1\r\nEND:VCARD\r\n".as_slice(),
        b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:;;;;\r\nFN:Alice Example\r\nTEL:1\r\nEND:VCARD\r\n".as_slice(),
    ] {
        let parsed = read(input);
        assert_eq!(parsed.given_name, "Alice");
        assert_eq!(parsed.family_name, "Example");
    }
}

#[test]
fn marks_inside_other_characters_do_not_split_fields() {
    fn parse(lines: &[&str]) -> Contact<'static> {
        let input = ["BEGIN:VCARD", "VERSION:3.0"].into_iter().chain(lines.iter().copied())
            .chain(["TEL:1", "END:VCARD", ""]).collect::<Vec<_>>().join("\r\n");
        read(input.as_bytes())
    }
    let joined = parse(&["N:Пет;\u{301}ров;А\u{600};нна\u{37e}J;;", "ORG:a\\\u{301};b", "TITLE:c\\n\u{301}\\\\n\\"]);
    assert_eq!([joined.family_name.as_ref(), joined.given_name.as_ref(), joined.middle_name.as_ref()], ["Пет;\u{301}ров", "А\u{600};нна", "J"]);
    assert_eq!(joined.organization, "a\\\u{301}");
    assert_eq!(joined.job_title, "cn\u{301}\\n");

    let quoted = parse(&["TITLE;X=\"a:b;c\":Lead: design", "item1.EMAIL;TYPE=\"home,work\":a@b.c", "item1.X-ABLabel:Дача", "TEL\u{37e}TYPE=CELL:2"]);
    assert_eq!(quoted.job_title, "Lead: design");
    let labels: Vec<_> = quoted.fields.iter().map(|field| field.label.as_deref()).collect();
    assert_eq!(labels, [Some("_$!<Mobile>!$_"), Some(""), Some("Дача")]);
}

#[test]
fn photo_does_not_change_the_contact() {
    let fields = "N:Петрова;Анна;;;\r\nTEL;TYPE=CELL:+14155552671\r\n";
    let photo = format!("PHOTO;ENCODING=b;TYPE=JPEG:{}==\r\n", vec!["Qk+/".repeat(18); 1500].join("\r\n "));
    for lines in [format!("{fields}{photo}"), format!("{photo}{fields}")] {
        let input = format!("BEGIN:VCARD\r\nVERSION:3.0\r\n{lines}END:VCARD\r\n");
        let parsed = read(input.as_bytes());
        assert_eq!(format!("{}{}", parsed.family_name, parsed.given_name), "ПетроваАнна");
        assert_eq!(parsed.fields.iter().map(|field| field.value.as_ref()).collect::<Vec<_>>(), ["+14155552671"]);
    }
    let input = format!("BEGIN:VCARD\r\n{photo}END:VCARD\r\n");
    assert!(cards(input.as_bytes()).is_some_and(|parsed| !parsed.is_empty()));
}
