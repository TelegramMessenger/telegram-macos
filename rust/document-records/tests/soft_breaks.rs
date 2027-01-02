use telegram_document_records::cards;

#[test]
fn a_note_mentioning_quoted_printable_does_not_absorb_the_next_field() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Sam\r\n\
        NOTE:Quoted-printable escapes =\r\nTEL:123\r\n\
        TITLE:Quoted-printable =\r\nEMAIL:sam@example.org\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    let values: Vec<_> = cards[0].fields.iter().map(|field| field.value.as_ref()).collect();
    assert_eq!(values, ["123", "sam@example.org"]);
    assert_eq!(cards[0].job_title, "Quoted-printable =");
}

#[test]
fn a_folded_encoding_and_a_bare_encoding_still_allow_soft_breaks() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\n\
        TITLE;ENCODING=\r\n QUOTED-PRINTABLE:Co=\r\nordinator\r\n\
        ORG;QUOTED-PRINTABLE:Exam=\r\nple\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].job_title, "Coordinator");
    assert_eq!(cards[0].organization, "Example");
}

#[test]
fn folded_utf8_accepts_only_a_single_space_or_tab_after_crlf() {
    let prefix = "BEGIN:VCARD\r\nVERSION:4.0\r\nFN:René\r\nORG:".as_bytes();
    let suffix = b"\r\nEMAIL:rene@example.org\r\nEND:VCARD\r\n";
    let padding = "a".repeat(70);
    for (character, whitespace) in [("é", b' '), ("界", b'\t'), ("😀", b' ')] {
        let bytes = character.as_bytes();
        for split in 1..bytes.len() {
            let (start, end) = bytes.split_at(split);
            let data = [prefix, padding.as_bytes(), start, &[13, 10, whitespace], end, suffix].concat();
            let parsed = cards(&data).unwrap();
            assert_eq!(parsed[0].organization, format!("{padding}{character}"));
            assert_eq!(parsed[0].fields[0].value, "rene@example.org");
        }
    }
    for broken in [
        &b"\xc3\n \xa9"[..],
        b"\xc3\r\n\xa9",
        b"\xc3\r\n  \xa9",
        b"\xc3\r\n\t\xff",
        b"\xc0\r\n \x80",
    ] {
        assert!(cards(&[prefix, broken, suffix].concat()).is_none(), "{broken:?}");
    }
}

#[test]
fn malformed_card_encodings_and_a_utf8_mark_are_refused() {
    for data in [
        &b"\xff\x00\xff"[..],
        b"\x80",
        b"\xef\xbb\xbfBEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\r\n",
        b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Al\xffice;;;\r\nTEL:1\r\nEND:VCARD\r\n",
        b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nORG:Caf\xc3\r\nTEL:1\r\nEND:VCARD\r\n",
    ] {
        assert!(cards(data).is_none(), "{data:?}");
    }
}

#[test]
fn only_trailing_whitespace_is_ignored_on_card_boundaries() {
    let card = "BEGIN:VCARD \r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\t \r\n";
    assert_eq!(cards(card.as_bytes()).unwrap().len(), 1);
    let pair = card.repeat(2);
    let parsed = cards(pair.as_bytes()).unwrap();
    assert_eq!(parsed.len(), 2);
    assert_eq!(parsed[0].given_name, "Alice");
    let broken = card.replace("BEGIN:VCARD", "BEGIN:VCARD x");
    assert!(cards(broken.as_bytes()).is_none_or(|parsed| parsed.is_empty()));
}

#[test]
fn folded_hex_escapes_accept_lowercase_and_keep_literal_spaces() {
    for (encoded, expected) in [
        ("=d0=\r\n b2", "в"),
        ("=c3=\r\n a9", "é"),
        ("=e2=\r\n 82=\r\n ac", "€"),
        ("=D0=\r\n B2", "в"),
        ("=C3=\r\n A9", "é"),
        ("Head of the=\r\n sales team", "Head of the sales team"),
        ("=d0=98=\r\n =d0=b2", "И в"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:Example;Alice;;;\r\n\
             TITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:{encoded}\r\nTEL:1\r\nEND:VCARD\r\n"
        );
        let parsed = cards(data.as_bytes()).unwrap();
        assert_eq!(parsed[0].job_title, expected, "{encoded:?}");
    }
}

#[test]
fn plain_utf8_is_not_decoded_again_for_a_declared_charset() {
    for version in ["2.1", "3.0", "4.0"] {
        for charset in ["", ";CHARSET=UTF-8", ";CHARSET=windows-1251", ";CHARSET=ISO-8859-1", ";CHARSET=macintosh"] {
            let data = format!(
                "BEGIN:VCARD\r\nVERSION:{version}\r\nN{charset}:Иванов;Jörg;;;\r\n\
                 TITLE{charset}:山田 🚀\r\nTEL:1\r\nEND:VCARD\r\n"
            );
            let parsed = cards(data.as_bytes()).unwrap();
            let card = &parsed[0];
            assert_eq!(card.family_name, "Иванов", "{version}{charset}");
            assert_eq!(card.given_name, "Jörg", "{version}{charset}");
            assert_eq!(card.job_title, "山田 🚀", "{version}{charset}");
        }
    }
}

#[test]
fn quoted_names_use_the_declared_charset() {
    for (charset, source, expected) in [
        ("KOI8-R", "=E9=D7=C1=CE", "Иван"),
        ("koi8-u", "=E9=D7=C1=CE", "Иван"),
        ("ISO-8859-5", "=B8=D2=D0=DD", "Иван"),
        ("windows-1251", "=C8=E2=E0=ED", "Иван"),
        ("windows-1252", "O=92Brien", "O’Brien"),
        ("windows-1250", "Wa=B3=EAsa", "Wałęsa"),
        ("ISO-8859-2", "Wa=B3=EAsa", "Wałęsa"),
        ("ISO-8859-1", "M=FCller", "Müller"),
        ("ISO-8859-15", "=A4", "€"),
        ("ISO-8859-7", "=C1=E8", "Αθ"),
        ("windows-1253", "=C1=E8", "Αθ"),
        ("ISO-8859-9", "=DDz", "İz"),
        ("windows-1254", "=DDz", "İz"),
        ("SHIFT_JIS", "=8ER=93c", "山田"),
        ("EUC-JP", "=BB=B3=C5=C4", "山田"),
        ("EUC-JP", "A=A4=A2=A5=A2=BB=FE=F4=A4=8E=B1", "Aあア時瑤ｱ"),
        ("GB2312", "=CD=F5", "王"),
        ("GBK", "=CD=F5", "王"),
        ("GB18030", "=CD=F5", "王"),
        ("BIG5", "=A4=FD", "王"),
        ("EUC-KR", "=B1=E8", "김"),
        ("macintosh", "M=9Fller", "Müller"),
        ("UTF-8", "=E7=8E=8B", "王"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:{source};{source};;;\r\n\
             TEL:1\r\nEND:VCARD\r\n"
        );
        let parsed = cards(data.as_bytes()).unwrap();
        let card = &parsed[0];
        assert_eq!(card.family_name, expected, "{charset}");
        assert_eq!(card.given_name, expected, "{charset}");
        assert!(card.job_title.is_empty(), "{charset}");
    }
}

#[test]
fn quoted_names_without_a_charset_prefer_utf8_and_fall_back_to_macintosh() {
    for (source, family, given) in [
        ("=D0=98=D0=B2;M=C3=BCller", "Ив", "Müller"),
        ("M=9Fller;J=9Arg", "Müller", "Jörg"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN;ENCODING=QUOTED-PRINTABLE:{source};;;\r\nTEL:1\r\nEND:VCARD\r\n"
        );
        let parsed = cards(data.as_bytes()).unwrap();
        let card = &parsed[0];
        assert_eq!(card.family_name, family);
        assert_eq!(card.given_name, given);
        assert!(card.job_title.is_empty());
    }
}

#[test]
fn quoted_breaks_distinguish_literal_spaces_from_split_hex_escapes() {
    for (source, expected) in [
        ("Head of the=\r\n sales team", "Head of the sales team"),
        ("Head of the =\r\nsales team", "Head of the sales team"),
        ("=D0=98=\r\n =D0=B2", "И в"),
        ("=D0=98\r\n =D0=B2", "Ив"),
        ("=D0=\r\n 98=D0=B2", "Ив"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nTITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:{source}\r\n\
             TEL:1\r\nEND:VCARD\r\n"
        );
        assert_eq!(cards(data.as_bytes()).unwrap()[0].job_title, expected, "{source:?}");
    }
    for (version, line, expected) in [
        ("2.1", "TITLE;ENCODING=\r\n QUOTED-PRINTABLE:Head=\r\n of sales", "Head of sales"),
        ("3.0", "TITLE:a=\r\n b", "a=b"),
    ] {
        let data = format!("BEGIN:VCARD\r\nVERSION:{version}\r\n{line}\r\nTEL:1\r\nEND:VCARD\r\n");
        assert_eq!(cards(data.as_bytes()).unwrap()[0].job_title, expected, "{line:?}");
    }
}

#[test]
fn folded_organization_and_email_accept_lf_and_tab() {
    let data = b"BEGIN:VCARD\nVERSION:3.0\nN:Example;Alice;;;\nORG:A very long organi\n zation na\n\tme folded\n\
                 EMAIL:al\n ice@example.org\nTEL;TYPE=CELL:+14155552671\nEND:VCARD\n";
    let parsed = cards(data).unwrap();
    assert_eq!(parsed[0].organization, "A very long organization name folded");
    let email = parsed[0].fields.iter().find(|field| field.kind == telegram_document_records::FieldKind::Email);
    assert_eq!(email.unwrap().value, "alice@example.org");
}

#[test]
fn quoted_utf8_names_and_a_soft_break_in_the_organization() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\n\
                 N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9F=D0=B5=D1=82;=D0=90=D0=BD=D0=BD=D0=B0;;;\r\n\
                 ORG;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9A=D0=B0=D1=84=D0=B5=\r\n=20=D0=81=D0=BB=D0=BA=D0=B0\r\n\
                 TEL:1\r\nEND:VCARD\r\n";
    let parsed = cards(data).unwrap();
    assert_eq!(parsed[0].given_name, "Анна");
    assert_eq!(parsed[0].family_name, "Пет");
    assert_eq!(parsed[0].organization, "Кафе Ёлка");
}

#[test]
fn a_large_folded_photo_does_not_change_contact_fields() {
    let fields = "N:Петрова;Анна;;;\r\nTEL;TYPE=CELL:+14155552671\r\n";
    let payload = vec!["Qk+/".repeat(18); 1500].join("\r\n ");
    let photo = format!("PHOTO;ENCODING=b;TYPE=JPEG:{payload}==\r\n");
    for lines in [format!("{fields}{photo}"), format!("{photo}{fields}")] {
        let data = format!("BEGIN:VCARD\r\nVERSION:3.0\r\n{lines}END:VCARD\r\n");
        let parsed = cards(data.as_bytes()).unwrap();
        assert_eq!(parsed[0].family_name, "Петрова");
        assert_eq!(parsed[0].given_name, "Анна");
        assert_eq!(parsed[0].fields.len(), 1);
        assert_eq!(parsed[0].fields[0].value, "+14155552671");
    }
    let data = format!("BEGIN:VCARD\r\n{photo}END:VCARD\r\n");
    assert_eq!(cards(data.as_bytes()).unwrap().len(), 1);
}
