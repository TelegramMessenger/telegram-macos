use telegram_document_records::limits::*;
use telegram_document_records::*;

const CARD: &str = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL;TYPE=CELL:+14155552671\r\nEND:VCARD\r\n";
const LABELS: Labels = Labels { image_with_text: "{alt}", image: "{host}" };
const PAGE: Page = Page { text: "", count: 1, size: [1.0; 2], rendered_size: [1.0; 2], image_size: [1.0; 2] };
const PARAGRAPH: Component = Component { identity: 1, kind: 0, value: 0, hint: None, columns: &[] };
const QUOTE: Component = Component { identity: 2, kind: 6, ..PARAGRAPH };
const HOME: &str = "_$!<Home>!$_";

fn field(kind: FieldKind, value: &str, identifier: &str) -> Field<'static> {
    Field { kind, label: None, value: value.to_owned().into(), identifier: identifier.to_owned().into() }
}

fn emails(count: usize) -> Vec<Field<'static>> {
    (0..count).map(|index| field(FieldKind::Email, "email", &format!("e{index}"))).collect()
}

fn with_fields(fields: Vec<Field>) -> Contact {
    Contact { fields, ..Contact::default() }
}

fn read_card(bytes: &[u8]) -> Option<Contact<'_>> {
    contact(bytes, |phone| Some(phone.to_owned()))
}

fn card_with(lines: &str) -> String {
    format!("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\n{lines}END:VCARD\r\n")
}

fn accepts_run(text: &str, run: Run) -> bool {
    Text::new(text, &[run]).is_some()
}

fn accepts_bold(text: &str, ranges: &[(u32, u32)]) -> bool {
    let entity = |&(location, length)| Entity { location, length, style: Style::Bold };
    let entities: Vec<_> = ranges.iter().map(entity).collect();
    let inline = Inline::new(text, &entities, false);
    inline.is_some_and(|inline| inline.write().is_some())
}

fn mark(text: String) -> Mark<'static> {
    let [top_right, bottom_left, bottom_right] = [[0.0; 2]; 3];
    let bounds = [0.5, 0.5, 0.25, 0.5];
    Mark { kind: MarkKind::Code, text: text.into(), top_left: [0.5, 1.0], top_right, bottom_left, bottom_right, bounds }
}

fn come_back(marks: &[Mark]) -> bool {
    write_marks(marks).is_some_and(|bytes| read_marks(&bytes).is_some_and(|read| read == marks))
}

#[test]
fn a_card_has_a_size_a_count_and_fields_within_limits() {
    let padded = |size: usize| [CARD.as_bytes(), &vec![b'\n'; size - CARD.len()]].concat();
    assert!(read_card(&padded(CONTACT_BYTES)).is_some());
    assert!(read_card(&padded(CONTACT_BYTES + 1)).is_none());
    assert_eq!(cards(&padded(CONTACT_BYTES)).map(|cards| cards.len()), Some(1));
    assert!(cards(&padded(CONTACT_BYTES + 1)).is_none());
    assert!(read_card(CARD.repeat(CONTACT_CARDS).as_bytes()).is_some());
    let mut formatted = 0;
    let count_phones = |_: &str| {
        formatted += 1;
        None
    };
    assert!(contact(CARD.repeat(CONTACT_CARDS + 1).as_bytes(), count_phones).is_none());
    assert_eq!(formatted, 0);
    let of_emails = |count: usize| {
        card_with(&(0..count).map(|index| format!("EMAIL:a{index}@example.org\r\n")).collect::<String>())
    };
    assert!(read_card(of_emails(CONTACT_FIELDS_OF_A_KIND).as_bytes()).is_some());
    assert!(read_card(of_emails(CONTACT_FIELDS_OF_A_KIND + 1).as_bytes()).is_none());
    for (size, is_read) in [(1024, true), (1025, false)] {
        let card = card_with(&format!("ORG:{}\r\nTEL:1\r\n", "x".repeat(size)));
        assert_eq!(read_card(card.as_bytes()).is_some(), is_read);
    }
    let long = |size| card_with(&format!("TEL:{}\r\n", "1".repeat(size)));
    assert!(read_card(long(PHONE_UNITS).as_bytes()).is_some());
    assert!(read_card(long(PHONE_UNITS + 1).as_bytes()).is_none());
}

#[test]
fn a_contact_keeps_its_limits() {
    let name = |text: String| Contact { given_name: text.into(), ..Contact::default() }.is_valid();
    assert!(name("😀".repeat(512)) && !name("😀".repeat(513)));
    assert!(with_fields(emails(16)).is_valid() && !with_fields(emails(17)).is_valid());
    let mixed = |count: usize| -> Vec<_> {
        (0..count).map(|index| field(FieldKind::ALL[index % 6], "v", &format!("i{index}"))).collect()
    };
    assert!(with_fields(mixed(CONTACT_FIELDS)).is_valid() && !with_fields(mixed(CONTACT_FIELDS + 1)).is_valid());
    let twice = vec![field(FieldKind::Email, "email", "é"), field(FieldKind::Phone, "1", "e\u{301}")];
    assert!(!with_fields(twice).is_valid());
    for identifier in ["job_company", "job_title", "birthday", ""] {
        assert!(!with_fields(vec![field(FieldKind::Email, "email", identifier)]).is_valid());
    }
    let full = |count: usize| {
        let value = "x".repeat(2048);
        (0..count).map(|index| field(FieldKind::ALL[index % 2], &value, &format!("{index:02}"))).collect()
    };
    assert!(with_fields(full(15)).is_valid() && !with_fields(full(16)).is_valid());
    let blank = vec![b' '; CONTACT_REPLY_BYTES + 1];
    assert!(Contact::read(&blank).is_none());
    let bytes = with_fields(emails(1)).write().unwrap();
    for at in [8, 36, 40, 44, 48, 52] {
        let forged = [&bytes[..at], &[255; 4], &bytes[at + 4..]].concat();
        assert!(Contact::read(&forged).is_none(), "{at}");
    }
}

#[test]
fn each_vcard_url_keeps_its_semicolons() {
    let home = "https://example.org/catalog;edition=2/item";
    let work = "https://example.org/?a=1;b=2";
    let card = card_with(&format!("URL;TYPE=HOME:{home}\r\nURL;TYPE=WORK:{work}\r\nURL:https://example.net/\r\n"));
    let contact = read_card(card.as_bytes()).unwrap();
    let urls: Vec<_> = contact.of_kind(FieldKind::Link).map(|field| field.value.as_ref()).collect();
    assert_eq!(urls, [home, work, "https://example.net/"]);
}

#[test]
fn empty_url_prefixes_do_not_displace_later_addresses() {
    let lines = "URL:https://example.org/a;b\r\n".repeat(CONTACT_FIELDS_OF_A_KIND - 1);
    let card = card_with(&format!("URL:;\r\n{lines}URL:;ignored\r\nURL:https://example.net/last\r\n"));
    let contact = read_card(card.as_bytes()).unwrap();
    assert_eq!(contact.fields.len(), CONTACT_FIELDS_OF_A_KIND);
    let last = contact.fields.last().unwrap();
    assert_eq!(last.value, "https://example.net/last");
    assert_eq!(last.identifier, "url-15");
    let extra = card_with(&format!("URL:https://example.net/first\r\n{lines}URL:https://example.net/last\r\n"));
    assert!(read_card(extra.as_bytes()).is_none());
}

#[test]
fn an_address_of_a_card_has_all_its_parts() {
    for (line, label, address) in [
        ("ADR;TYPE=HOME:;;1 Main St;Springfield;IL;62701;USA", HOME, "1 Main St\nSpringfield\nIL\n62701\nUSA"),
        (
            "ADR;TYPE=HOME:;;ул. Ленина\\, 5;Казань;Татарстан;420000;Россия",
            HOME,
            "ул. Ленина, 5\nКазань\nТатарстан\n420000\nРоссия",
        ),
        ("ADR:Box 7;Flat 2;1 Main St;London;;SW1;UK", "", "Box 7\n1 Main St\nFlat 2\nLondon\nSW1\nUK"),
        ("ADR:;;1 Main St;;;;UK", "", "1 Main St\nUK"),
        ("ADR:;;;;Татарстан;420000;", "", "Татарстан\n420000"),
    ] {
        let card = card_with(&format!("{line}\r\n"));
        let contact = read_card(card.as_bytes()).unwrap();
        let addresses: Vec<_> = contact.of_kind(FieldKind::Address).collect();
        assert_eq!(addresses.len(), 1, "{line}");
        assert_eq!((addresses[0].label.as_deref(), &*addresses[0].value), (Some(label), address), "{line}");
    }
}

#[test]
fn an_address_without_any_part_is_left_out() {
    let card = card_with("ADR;TYPE=HOME:;;;;;;\r\nADR:\r\nADR;TYPE=WORK:;; ;;;;\r\nADR:;;1 Main St;;;;\r\n");
    let contact = read_card(card.as_bytes()).unwrap();
    let addresses: Vec<_> = contact.of_kind(FieldKind::Address).map(|field| field.value.as_ref()).collect();
    assert_eq!(addresses, ["1 Main St"]);
}

#[test]
fn a_profile_of_an_iphone_card_keeps_its_user_name() {
    for (line, service, user) in [
        ("X-SOCIALPROFILE;type=Instagram;x-user=anna.example:x-apple:anna.example", "Instagram", "anna.example"),
        ("item1.X-SOCIALPROFILE;type=telegram:x-apple:anna_example", "telegram", "anna_example"),
        ("X-SOCIALPROFILE;type=twitter;x-user=Anna Example:x-apple:Anna%20Example", "Twitter", "Anna Example"),
        ("X-SOCIALPROFILE;type=VK:x-apple:%D0%90%D0%BD%D0%BD%D0%B0", "VK", "Анна"),
        ("X-SOCIALPROFILE;type=VK:x-apple:100%FF", "VK", "100%FF"),
        ("X-SOCIALPROFILE;type=VK:x-apple:%41%zz", "VK", "%41%zz"),
        ("X-SOCIALPROFILE;type=VK:https://vk.com/anna%20b", "VK", "https://vk.com/anna%20b"),
        ("X-SOCIALPROFILE:x-apple:anna", "", "anna"),
    ] {
        let card = card_with(&format!("{line}\r\n"));
        let contact = read_card(card.as_bytes()).unwrap();
        let profiles: Vec<_> = contact.of_kind(FieldKind::Profile).collect();
        assert_eq!(profiles.len(), 1, "{line}");
        assert_eq!((profiles[0].label.as_deref(), &*profiles[0].value), (Some(service), user), "{line}");
    }
}

#[test]
fn hebrew_vcard_organization_uses_its_declared_charset() {
    for charset in ["WINDOWS-1255", "cp1255"] {
        let card = card_with(&format!("ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=F9=EC=E5=ED\r\n"));
        assert_eq!(read_card(card.as_bytes()).unwrap().organization, "שלום", "{charset}");
    }
}

#[test]
fn arabic_vcard_job_title_uses_its_declared_charset() {
    for charset in ["WINDOWS-1256", "cp1256"] {
        let card = card_with(&format!("TITLE;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=E3=D1=CD=C8=C7\r\n"));
        assert_eq!(read_card(card.as_bytes()).unwrap().job_title, "مرحبا", "{charset}");
    }
}

#[test]
fn a_run_stays_in_its_text_and_in_its_values() {
    let run = Run { length: 1, ..Run::default() };
    let at = |location, length| Run { location, length, ..run };
    assert!(accepts_run("ab", at(0, 2)) && accepts_run("a😀b", at(1, 2)) && Text::new("", &[]).is_some());
    for (text, run) in [
        ("a", at(0, 2)),
        ("ab", at(1, 2)),
        ("a", at(1, 1)),
        ("a", at(0, 0)),
        ("a", at(u32::MAX, u32::MAX)),
        ("a😀b", at(1, 1)),
        ("a", Run { font_size: Some(0.0), ..run }),
        ("a", Run { font_size: Some(512.5), ..run }),
        ("a", Run { font_size: Some(f64::NAN), ..run }),
        ("a", Run { foreground: Some([0.0, 0.0, 0.0, 1.5]), ..run }),
        ("a", Run { background: Some([f64::NAN; 4]), ..run }),
        ("a", Run { alignment: Some(5), ..run }),
        ("a", Run { underline: Some(0x10000), ..run }),
        ("a", Run { font_name: Some(&"x".repeat(257)), ..run }),
        ("a", Run { link: Some(&"x".repeat(LINK_BYTES + 1)), ..run }),
        ("a", Run { attachment: Some(Attachment { data: b"", filename: "a", preview: None }), ..run }),
    ] {
        assert!(!accepts_run(text, run), "{text} {run:?}");
    }
    let longest = "a".repeat(TEXT_UNITS);
    assert!(Text::new(&longest, &[]).is_some() && Text::new(&(longest + "a"), &[]).is_none());
    let text = "a".repeat(RUNS + 1);
    let runs: Vec<_> = (0..=RUNS as u32).map(|location| at(location, 1)).collect();
    assert!(Text::new(&text, &runs[1..]).is_some() && Text::new(&text, &runs).is_none());
}

#[test]
fn a_run_ends_only_between_letters() {
    for shift in 0..40 {
        let text = "x".repeat(shift) + &"window 😀 é漢字 ".repeat(9);
        let mut spans = Vec::new();
        for (offset, letter) in text.char_indices() {
            let location = text[..offset].encode_utf16().count() as u32;
            spans.push((location, offset));
            assert_eq!(letter.len_utf16() == 1, accepts_run(&text, Run { location, length: 1, ..Run::default() }));
        }
        for &(length, offset) in &spans[1..] {
            let run = [Run { length, ..Run::default() }];
            let cut: Vec<_> = Text::new(&text, &run).unwrap().spans().map(|span| span.text).collect();
            assert_eq!(cut, [&text[..offset], &text[offset..]]);
        }
    }
}

#[test]
fn an_attachment_has_a_file_name_and_a_size_within_limits() {
    let accepts = |filename: &str, data: &[u8]| {
        let attachment = Some(Attachment { data, filename, preview: None });
        accepts_run("\u{FFFC}", Run { length: 1, attachment, ..Run::default() })
    };
    assert!(accepts("a.png", b"data") && accepts(&"x".repeat(1024), b""));
    for name in ["", ".", "..", "a/b", "a\\b", "a:b", "a\0", &"x".repeat(1025)] {
        assert!(!accepts(name, b"data"), "{name:?}");
    }
    let data = vec![0; INPUT_BYTES + 1];
    assert!(accepts("a", &data[1..]) && !accepts("a", &data));
    let half = Some(Attachment { data: &data[..INPUT_BYTES / 2 + 1], filename: "a", preview: None });
    let run = Run { length: 1, attachment: half, ..Run::default() };
    assert!(Text::new("\u{FFFC}\u{FFFC}", &[run]).is_some());
    assert!(Text::new("\u{FFFC}\u{FFFC}", &[run, Run { location: 1, ..run }]).is_none());
}

#[test]
fn shared_text_has_no_files_and_only_safe_links() {
    let is_sanitized = |text: &str, link| {
        let run = [Run { length: 1, link, ..Run::default() }];
        Text::new(text, &run).unwrap().is_sanitized()
    };
    assert!(is_sanitized("x", None) && is_sanitized("x", Some("https://example.org")));
    assert!(!is_sanitized("x", Some("javascript:alert(1)")) && !is_sanitized("x\u{FFFC}", None));
    let far = "漢".repeat(100);
    assert!(is_sanitized(&format!("{far}\u{FF01}"), None) && !is_sanitized(&format!("{far}\u{FFFC}"), None));
    let longest = "a".repeat(SHARED_TEXT_UNITS);
    assert!(is_sanitized(&longest, None) && !is_sanitized(&(longest + "a"), None));
}

#[test]
fn inline_entities_follow_the_characters_and_their_order() {
    for (text, ranges, is_valid) in [
        ("", &[][..], true),
        ("", &[(0, 1)], false),
        ("да", &[(0, 2)], true),
        ("да", &[(0, 3)], false),
        ("да", &[(1, 0)], false),
        ("a😀b", &[(0, 1), (1, 2), (3, 1)], true),
        ("a😀b", &[(1, 1)], false),
        ("a😀b", &[(2, 1)], false),
        ("e\u{301}", &[(1, 1)], true),
        ("one two", &[(0, 3), (4, 3)], true),
        ("one two", &[(4, 3), (0, 3)], false),
        ("one two", &[(0, 3), (2, 2)], false),
        ("\u{FFFB}\u{FBFC}\u{2FFC}\u{1FFFC}", &[(0, 5)], true),
        ("\u{FFFC}one", &[], false),
        ("one\u{FFFC}", &[(0, 4)], false),
    ] {
        assert_eq!(accepts_bold(text, ranges), is_valid, "{text} {ranges:?}");
    }
    for letter in ["a", "漢", "😀"] {
        let longest = letter.repeat(SHARED_TEXT_UNITS / letter.encode_utf16().count());
        assert!(accepts_bold(&longest, &[(0, SHARED_TEXT_UNITS as u32)]));
        assert!(!accepts_bold(&(longest + "a"), &[(0, SHARED_TEXT_UNITS as u32)]));
    }
    let text = "a".repeat(SHARED_RUNS + 1);
    let ranges: Vec<_> = (0..=SHARED_RUNS as u32).map(|location| (location, 1)).collect();
    assert!(accepts_bold(&text, &ranges[1..]) && !accepts_bold(&text, &ranges));
    for (style, is_valid) in [
        (Style::Link("https://example.org"), true),
        (Style::Link("javascript:alert(1)"), false),
        (Style::Block { language: Some(&"x".repeat(256)) }, true),
        (Style::Block { language: Some(&"x".repeat(257)) }, false),
    ] {
        let entity = [Entity { location: 0, length: 1, style }];
        let bytes = Inline::new("a", &entity, false).and_then(|inline| inline.write());
        assert_eq!(bytes.is_some(), is_valid, "{style:?}");
    }
}

#[test]
fn a_forged_message_is_refused() {
    let entity = [Entity { location: 0, length: 1, style: Style::Bold }];
    let inline = Inline::new("ab", &entity, false).unwrap().write().unwrap();
    assert_eq!(inline.len(), 34);
    let forged = |bytes: &[u8], at: usize, byte: u8| {
        let mut bytes = bytes.to_vec();
        bytes[at] = byte;
        bytes
    };
    for (at, byte) in [(7, 2), (8, 2), (16, 255), (18, 2), (22, 2), (26, 0), (26, 3), (29, 255), (30, 7), (30, 10)] {
        assert!(Inline::read(&forged(&inline, at, byte)).is_none(), "{at} {byte}");
    }
    let request = Request::Text { data: b"source", format: Format::Html, labels: None }.write().unwrap();
    for (at, byte) in [(7, 2), (8, 4), (8, 11), (8, 13), (11, 0x80), (12, 1), (12, 2), (16, 5), (19, 255)] {
        assert!(Request::read(&forged(&request, at, byte)).is_none(), "{at} {byte}");
    }
    let locked = Request::Text { data: b"source", format: Format::InlineMarkdown, labels: Some(LABELS) };
    let locked = locked.write().unwrap();
    assert!(Request::read(&forged(&locked, 20, 255)).is_none());
    assert!(Request::read(&forged(&locked, 8, Format::OutgoingMarkdown as u8)).is_none());
}

#[test]
fn a_request_carries_only_what_its_format_takes() {
    let accepts = |data: &[u8], format, labels| Request::Text { data, format, labels }.write().is_some();
    let data = vec![0; INPUT_BYTES + 1];
    for format in Format::ALL {
        let is_left_out = matches!(format, Format::Markdown | Format::SanitizedMarkdown | Format::PreparedMarkdown);
        let takes_labels = matches!(format, Format::InlineMarkdown | Format::StreamingMarkdown);
        assert_eq!(accepts(b"a", format, None), !is_left_out, "{format:?}");
        assert_eq!(accepts(b"a", format, Some(LABELS)), takes_labels, "{format:?}");
        assert!(!accepts(b"", format, None) && !accepts(&data[..=format.limit()], format, None), "{format:?}");
        if format.limit() < INPUT_BYTES && !is_left_out {
            assert!(accepts(&data[..format.limit()], format, None), "{format:?}");
        }
    }
    assert!(!accepts(&data[1..], Format::Html, None));
    let long = "x".repeat(4097);
    for labels in [Labels { image: &long, ..LABELS }, Labels { image_with_text: &long, ..LABELS }] {
        assert!(!accepts(b"a", Format::InlineMarkdown, Some(labels)));
    }
    assert_eq!(Request::Contact(&[7]).write().unwrap(), b"DOCIMPQ\x01\0\0\0\0\x01\0\0\0\x07");
    assert!(Request::Contact(&data[..CONTACT_BYTES]).write().is_some());
    assert!(Request::Contact(&data[..=CONTACT_BYTES]).write().is_none() && Request::Contact(b"").write().is_none());
}

#[test]
fn a_reply_answers_its_own_request() {
    let text = |link| {
        let run = [Run { length: 1, link, ..Run::default() }];
        Text::new("a", &run).unwrap().write().unwrap()
    };
    let inline = |style, wants_page| {
        let entity = [Entity { location: 0, length: 1, style }];
        Inline::new("a", &entity, wants_page).unwrap().write().unwrap()
    };
    let request = |format, labels| Request::Text { data: b"source", format, labels };
    let requests = [
        request(Format::Html, None),
        request(Format::SanitizedHtml, None),
        request(Format::InlineMarkdown, None),
        request(Format::InlineMarkdown, Some(LABELS)),
        Request::Contact(b"source"),
    ];
    for (reply, accepted) in [
        (text(None), [true, true, false, false, false]),
        (text(Some("file:///etc/passwd")), [true, false, false, false, false]),
        (inline(Style::Bold, false), [false, false, true, true, false]),
        (inline(Style::Link("https://example.org"), false), [false, false, true, false, false]),
        (inline(Style::Bold, true), [false, false, true, false, false]),
        (Contact::default().write().unwrap(), [false, false, false, false, true]),
        (Reply::Rejected.write(), [true; 5]),
        (Vec::new(), [false; 5]),
    ] {
        assert_eq!(requests.map(|request| Reply::read(&reply, &request).is_some()), accepted);
    }
    let name = "x".repeat(1025).into();
    assert_eq!(Reply::Contact(Contact { given_name: name, ..Contact::default() }).write(), Reply::Rejected.write());
}

#[test]
fn a_page_has_a_number_a_size_and_a_text_within_limits() {
    let whole = "🦆".repeat(TEXT_UNITS / 2);
    let largest =
        Page { text: &whole, count: 100_000, size: [1e6; 2], rendered_size: [8192.0; 2], image_size: [1e6; 2] };
    assert_eq!(Page::read(&largest.write().unwrap()), Some(largest));
    for page in [
        Page { text: &(whole.clone() + "a"), ..PAGE },
        Page { count: 0, ..PAGE },
        Page { count: 100_001, ..PAGE },
        Page { size: [f64::INFINITY, 1.0], ..PAGE },
        Page { size: [1.0, 0.0], ..PAGE },
        Page { rendered_size: [8193.0, 1.0], ..PAGE },
        Page { image_size: [f64::NAN, 1.0], ..PAGE },
    ] {
        assert!(page.write().is_none());
    }
    let bytes = Page { text: "Résumé", ..PAGE }.write().unwrap();
    for (at, forged) in
        [(0, &[0][..]), (8, &[0; 4]), (12, &f64::NAN.to_le_bytes()), (28, &[0; 8]), (60, &[255; 4]), (65, &[255])]
    {
        let forged = [&bytes[..at], forged, &bytes[at + forged.len()..]].concat();
        assert!(Page::read(&forged).is_none(), "{at}");
    }
}

#[test]
fn a_frame_has_whole_sides_and_a_known_format() {
    let frame = |side: [f64; 2], bits, info| {
        let page = Page { size: side, rendered_size: side, image_size: side, ..PAGE };
        RasterFrame { page, bits, pixel_bits: bits * 4, info, color: 0, profile: &[] }
    };
    let largest = frame([8192.0; 2], 8, 0x2002);
    let bytes = largest.write_header().unwrap();
    assert_eq!(RasterFrame::read_header(&bytes, 7), Some(largest));
    assert_eq!(largest.row_bytes(), Some(32768));
    for frame in [
        frame([8192.0; 2], 16, 0x1101),
        frame([8193.0, 1.0], 8, 0x2002),
        frame([1.5, 1.0], 8, 0x2002),
        frame([f64::NAN, 1.0], 8, 0x2002),
        frame([1.0; 2], 16, 0x2002),
        frame([1.0; 2], 8, 0x1101),
        RasterFrame { color: RasterFrame::DISPLAY_COLOR, ..largest },
        RasterFrame { profile: &[0; 32], ..largest },
    ] {
        assert!(frame.write_header().is_none(), "{frame:?}");
    }
    for (at, value) in [
        (8, 0),
        (8, 71),
        (8, u32::MAX),
        (12, 16),
        (16, 64),
        (16, 128),
        (20, 0),
        (20, 0x1101),
        (20, u32::MAX),
        (24, 7),
        (24, u32::MAX - 1),
    ] {
        let forged = [&bytes[..at], &value.to_le_bytes(), &bytes[at + 4..]].concat();
        assert!(RasterFrame::read_header(&forged, 7).is_none(), "{at} {value}");
    }
    for version in [0, 2, 3, 4, 255] {
        assert!(RasterFrame::read_header(&[&bytes[..7], &[version], &bytes[8..]].concat(), 7).is_none());
    }
}

#[test]
fn a_surface_holds_its_picture() {
    let layout = SurfaceLayout {
        width: 8,
        height: 8,
        pixel_bytes: 8,
        bytes_per_row: 64,
        allocation: 512,
        planes: 0,
        format: 0x5247_6841,
    };
    let is_valid = |layout: SurfaceLayout| layout.is_valid(8, 8, 8, 0x5247_6841);
    assert!(is_valid(layout));
    for layout in [
        SurfaceLayout { bytes_per_row: 63, ..layout },
        SurfaceLayout { allocation: 511, ..layout },
        SurfaceLayout { bytes_per_row: usize::MAX, allocation: usize::MAX, ..layout },
        SurfaceLayout { allocation: PIXEL_BYTES + 1, ..layout },
        SurfaceLayout { planes: 1, ..layout },
        SurfaceLayout { width: 9, ..layout },
        SurfaceLayout { height: 9, ..layout },
        SurfaceLayout { pixel_bytes: 4, ..layout },
        SurfaceLayout { format: 0x4247_5241, ..layout },
    ] {
        assert!(!is_valid(layout), "{layout:?}");
    }
    for width in [0, 8193, usize::MAX] {
        assert!(!SurfaceLayout { width, ..layout }.is_valid(width, 8, 8, 0x5247_6841));
    }
}

#[test]
fn a_picture_has_its_pixels_and_sides_within_limits() {
    let pixels = vec![0; INPUT_BYTES + 4];
    let accepts = |width: u32, height: u32, size: [f64; 2], count: usize| {
        Preview { pixels: &pixels[..count], width, height, size }.write().is_some()
    };
    assert!(accepts(8192, 2048, [1.0; 2], INPUT_BYTES) && accepts(32, 32, [16.0; 2], 4096));
    assert!(!accepts(4097, 4096, [1.0; 2], INPUT_BYTES + 4) && !accepts(8193, 1, [1.0; 2], 8193 * 4));
    assert!(!accepts(32, 32, [16.0; 2], 4095) && !accepts(0, 32, [16.0; 2], 0));
    assert!(!accepts(1, 1, [f64::NAN, 1.0], 4) && !accepts(1, 1, [0.0, 1.0], 4) && !accepts(1, 1, [8193.0, 1.0], 4));
    let icon = Favicon { data: b"icon", size: [20.0; 2], scale: 2.0, allows_svg: true };
    assert!(icon.write().is_some());
    for icon in [
        Favicon { data: b"", ..icon },
        Favicon { data: &pixels[..=INPUT_BYTES], ..icon },
        Favicon { size: [f64::NAN, 20.0], ..icon },
        Favicon { size: [8193.0, 20.0], ..icon },
        Favicon { scale: f64::INFINITY, ..icon },
    ] {
        assert!(icon.write().is_none());
    }
}

#[test]
fn a_wallpaper_and_its_places_stay_within_limits() {
    let data = vec![0; WALLPAPER_BYTES + 1];
    let input = Wallpaper { data: &data[1..], size: [2048.0; 2], scale: 2.0, pattern: None, render: false };
    assert!(input.write().is_some());
    for input in [
        Wallpaper { data: &data, ..input },
        Wallpaper { data: b"", ..input },
        Wallpaper { size: [2049.0, 1.0], ..input },
        Wallpaper { size: [0.5, 1.0], ..input },
        Wallpaper { scale: 3.5, ..input },
        Wallpaper { scale: f64::NAN, ..input },
    ] {
        assert!(input.write().is_none());
    }
    let places = |count, neat_spot| {
        let slots = vec![[1.0, 2.0, 3.0, 4.0]; count];
        let metadata = Metadata { image_size: [10.0; 2], scale: 1.0, offset: [0.0; 2], slots, neat_spot };
        metadata.write().is_some_and(|bytes| Metadata::read(&bytes) == Some(metadata))
    };
    assert!(places(WALLPAPER_SLOTS, 4095) && !places(WALLPAPER_SLOTS + 1, 0) && !places(3, 3) && !places(0, 0));
    let bytes = [vec![b' '; WALLPAPER_JSON_BYTES], b"{}".to_vec()].concat();
    assert!(Metadata::read(&bytes).is_none());
}

#[test]
fn marks_have_a_count_a_text_and_places_within_limits() {
    let small = |count| vec![mark("a".to_owned()); count];
    assert!(come_back(&[]) && come_back(&small(MARKS)) && !come_back(&small(MARKS + 1)));
    let half = mark("a".repeat(TEXT_UNITS / 2));
    assert!(come_back(&[half.clone(), half.clone()]));
    assert!(!come_back(&[half.clone(), half, mark("a".to_owned())]));
    for (x, width, is_valid) in [
        (0.5, 0.25, true),
        (1.0, 0.25, true),
        (1.02, 0.25, false),
        (-0.02, 0.25, false),
        (f64::NAN, 0.25, false),
        (0.5, 0.52, false),
        (0.5, f64::INFINITY, false),
    ] {
        let mut changed = mark("a".to_owned());
        changed.top_left[0] = x;
        changed.bounds[2] = width;
        assert_eq!(come_back(&[changed]), is_valid, "{x} {width}");
    }
    assert!(read_marks(&vec![b' '; REPLY_BYTES + 1]).is_none());
}

#[test]
fn a_deep_value_is_refused_without_a_deep_call() {
    for (depth, is_read) in [(500, true), (513, false), (1 << 20, false)] {
        for (open, close) in [("[", "]"), ("{\"a\":", "}")] {
            let inner = if open == "[" { "" } else { "0" };
            let deep = [&open.repeat(depth), inner, &close.repeat(depth)].concat();
            let subject = format!("{{\"width\":4,\"height\":4,\"rect\":[[0.25,0.25],[0.5,0.5]],\"more\":{deep}}}");
            assert_eq!(Subject::read(subject.as_bytes()).is_some(), is_read, "{depth} {open}");
        }
    }
}

#[test]
fn a_subject_has_an_area_in_the_picture() {
    let subject = Subject { width: 4096, height: 1, rect: [0.25, 0.125, 0.5, 0.25] };
    assert!(subject.is_valid());
    for rect in [[0.25, 0.125, 0.0, 0.25], [0.25, 0.125, 0.5, 0.0], [0.25, 0.125, 0.5, 0.95], [f64::NAN, 0.1, 0.5, 0.5]]
    {
        assert!(!Subject { rect, ..subject }.is_valid(), "{rect:?}");
    }
    assert!(!Subject { width: 0, ..subject }.is_valid() && !Subject { height: 4097, ..subject }.is_valid());
    let (mut pixels, row) = (vec![0; 64], 16);
    pixels[row + 4..row + 8].copy_from_slice(&[1, 2, 3, 9]);
    pixels[row * 2 + 8..row * 2 + 12].copy_from_slice(&[4, 5, 6, 255]);
    let cut = crop(&pixels, 3, 4, row).unwrap();
    assert_eq!(cut.rgba, [3, 2, 1, 9, 0, 0, 0, 0, 0, 0, 0, 0, 6, 5, 4, 255]);
    assert_eq!([cut.subject.width, cut.subject.height], [2, 2]);
    assert!(crop(&pixels[..63], 3, 4, row).is_none() && crop(&pixels, 3, 4, 11).is_none());
    assert!(crop(&pixels, 0, 4, row).is_none() && crop(&pixels, 8193, 1, 32772).is_none());
    assert!(crop(&pixels, 3, 4, usize::MAX).is_none() && crop(&[8; 64], 4, 4, row).is_none());
}

#[test]
fn a_subject_is_cut_only_when_it_can_be_sent() {
    let mut line = vec![0; 8192 * 4];
    let mut size_between = |first: usize, last: usize, is_wide: bool| {
        line.fill(0);
        [first, last].into_iter().for_each(|pixel| line[pixel * 4 + 3] = 255);
        let cut = if is_wide { crop(&line, 8192, 1, 8192 * 4) } else { crop(&line, 1, 8192, 4) }?;
        assert!(cut.subject.write().is_some());
        Some([cut.subject.width, cut.subject.height])
    };
    assert_eq!(size_between(4096, 8191, true), Some([SUBJECT_SIDE, 1]));
    assert_eq!(size_between(4096, 8191, false), Some([1, SUBJECT_SIDE]));
    assert!(size_between(4095, 8191, true).is_none() && size_between(4095, 8191, false).is_none());
}

#[test]
fn a_prepared_text_is_covered_by_its_runs_and_one_tree() {
    fn run<'a>(components: &'a [Component<'a>], location: u32, length: u32) -> MarkdownRun<'a> {
        MarkdownRun { components, location, length, ..MarkdownRun::default() }
    }
    let one = [PARAGRAPH];
    let both = [PARAGRAPH, QUOTE];
    assert!(Markdown::new("", &[]).is_some());
    assert!(Markdown::new("xy", &[run(&both, 0, 1), run(&both, 1, 1)]).is_some());
    let wide = [Component { kind: 8, columns: &[0; 33], ..PARAGRAPH }];
    for (text, runs) in [
        ("xy", &[run(&one, 0, 1)][..]),
        ("xy", &[run(&one, 0, 1), run(&one, 0, 1)]),
        ("xy", &[run(&one, 1, 1), run(&one, 1, 1)]),
        ("x", &[run(&one, 0, u32::MAX)]),
        ("x", &[run(&one, 0, 0)]),
        ("🦆", &[run(&one, 0, 1), run(&one, 1, 1)]),
        ("xy", &[run(&both, 0, 1), run(&one, 1, 1)]),
        ("x", &[run(&[PARAGRAPH, PARAGRAPH], 0, 1)]),
        ("x", &[run(&[Component { identity: 0, ..PARAGRAPH }], 0, 1)]),
        ("x", &[run(&[Component { identity: 100_001, ..PARAGRAPH }], 0, 1)]),
        ("x", &[run(&[Component { kind: 12, ..PARAGRAPH }], 0, 1)]),
        ("x", &[run(&wide, 0, 1)]),
        ("x", &[MarkdownRun { inline: 0x200, ..run(&one, 0, 1) }]),
    ] {
        assert!(Markdown::new(text, runs).is_none(), "{text} {runs:?}");
    }
    let nested = |count: u32| (1..=count).map(|identity| Component { identity, ..QUOTE }).collect::<Vec<_>>();
    assert!(Markdown::new("x", &[run(&nested(128), 0, 1)]).is_some());
    assert!(Markdown::new("x", &[run(&nested(129), 0, 1)]).is_none());
    let nodes: Vec<_> = nested(10_001);
    let text = "x".repeat(nodes.len());
    let runs: Vec<_> = (0..).zip(&nodes).map(|(at, node)| run(std::slice::from_ref(node), at, 1)).collect();
    assert!(Markdown::new(&text[1..], &runs[..10_000]).is_some() && Markdown::new(&text, &runs).is_none());
}

#[test]
fn the_strings_of_a_prepared_text_have_a_size_with_the_hints_of_its_code() {
    let hint = "x".repeat((32 << 10) + 1);
    let code = |identity, size| [Component { identity, kind: 5, hint: Some(&hint[..size]), ..PARAGRAPH }];
    let is_accepted = |blocks: &[[Component; 1]], link| {
        let place = |(at, components)| MarkdownRun { location: at, length: 1, components, ..MarkdownRun::default() };
        let mut runs: Vec<_> = (0..).zip(blocks.iter().map(<[_; 1]>::as_slice)).map(place).collect();
        runs[0].link = link;
        Markdown::new(&"x".repeat(runs.len()), &runs).is_some()
    };
    assert!(is_accepted(&[code(1, 32 << 10)], None) && !is_accepted(&[code(1, (32 << 10) + 1)], None));
    let (different, same): (Vec<_>, Vec<_>) = (1..=512).map(|index| (code(index, 32 << 10), code(1, 32 << 10))).unzip();
    for blocks in [different, same] {
        assert!(is_accepted(&blocks, None) && !is_accepted(&blocks, Some("x")));
        assert!(is_accepted(&blocks[1..], Some(&hint[..32 << 10])));
    }
}

#[test]
fn a_link_has_a_length_and_leads_to_a_site_or_to_the_app() {
    let long = |size: usize| format!("https://example.org/{}", "a".repeat(size - 20));
    assert!(is_safe_link(&long(LINK_BYTES)) && !is_safe_link(&long(LINK_BYTES + 1)));
    for link in ["http://example.org", "HTTPS://example.org", "tg:", "tg://settings"] {
        assert!(is_safe_link(link), "{link}");
    }
    for link in ["", "example.org", "file:///etc/hosts", "javascript:alert(1)", "https://", "mailto:a@example.org"] {
        assert!(!is_safe_link(link), "{link}");
    }
}

#[test]
fn a_received_pdf_needs_its_service_wherever_the_header_starts() {
    let blank = |count: usize| [&vec![b'\n'; count][..], b"%PDF-1.7"].concat();
    assert!(needs_pdf_service(b"%PDF-1.7", false) && !needs_pdf_service(b"%PDF-1.7", true));
    assert!(needs_pdf_service(b"\xEF\xBB\xBF%PDF", false) && needs_pdf_service(&blank(1020), false));
    assert!(!needs_pdf_service(&blank(1021), false) && !needs_pdf_service(b"<svg>%PDF", false));
}

#[test]
fn utf16_positions_match_the_units_at_every_block_offset() {
    for padding in 0..64 {
        for suffix in ["", "café", "🦀中\0\u{301}", "\u{fffc}🦀", "🦀\u{fffc}🦀\u{fffc}"] {
            let text = "a".repeat(padding) + suffix;
            let units: Vec<_> = text.encode_utf16().collect();
            let n = units.len();
            let mut marks = vec![255; n.div_ceil(4)];
            assert_eq!(utf16_marks(text.as_bytes(), n, false, &mut marks), Some(n as u32));
            for (i, &unit) in units.iter().enumerate() {
                let expected = match unit {
                    0xdc00..=0xdfff => 1,
                    0xfffc => 2,
                    _ => 0,
                };
                assert_eq!((marks[i / 4] >> (i % 4 * 2)) & 3, expected);
            }
            assert_eq!(utf16_marks(text.as_bytes(), n, true, &mut marks).is_some(), !text.contains('\u{fffc}'));
            if n > 0 {
                marks.resize((n - 1).div_ceil(4), 0);
                assert_eq!(utf16_marks(text.as_bytes(), n - 1, false, &mut marks), None);
            }
        }
    }
    assert_eq!(utf16_marks(b"hello", 5, false, &mut [0]), None);
    assert_eq!(utf16_marks(b"", TEXT_UNITS + 1, false, &mut []), None);
}
