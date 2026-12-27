mod answers;

use telegram_document_records::*;

const PAGE: Page =
    Page { text: "Résumé 🦆", count: 3, size: [403.5, 601.25], rendered_size: [4.0, 3.0], image_size: [4.0, 3.0] };
const PREVIEW: Preview = Preview { pixels: &[7; 24], width: 3, height: 2, size: [1.5, 1.0] };
const LABELS: Labels = Labels { image_with_text: "{alt}", image: "зображення" };

fn records() -> Vec<(u8, Vec<u8>)> {
    let field = |kind, value: &'static str, identifier: &'static str| Field {
        kind,
        label: Some("work".into()),
        value: value.into(),
        identifier: identifier.into(),
    };
    let contact = Contact {
        given_name: "Аліса".into(),
        birthday: Some(Birthday { month: Some(2), day: Some(29), ..Birthday::default() }),
        fields: vec![field(FieldKind::Phone, "+1", "phone-0"), field(FieldKind::Email, "a@example.org", "email-0")],
        ..Contact::default()
    };
    let attachment = Attachment { data: b"data", filename: "a.png", preview: Some(PREVIEW) };
    let runs = [
        Run {
            length: 2,
            bold: true,
            font_name: Some("Menlo"),
            font_size: Some(12.0),
            underline: Some(1),
            strikethrough: Some(2),
            foreground: Some([0.0, 0.5, 1.0, 1.0]),
            background: Some([1.0; 4]),
            link: Some("https://example.org"),
            alignment: Some(4),
            ..Run::default()
        },
        Run { location: 3, length: 1, attachment: Some(attachment), ..Run::default() },
    ];
    let styles = [
        Style::Bold,
        Style::Italic,
        Style::Code,
        Style::Strikethrough,
        Style::Spoiler,
        Style::Quote { is_collapsed: false },
        Style::Quote { is_collapsed: true },
        Style::Link("tg://settings"),
        Style::Block { language: None },
        Style::Block { language: Some("swift") },
    ];
    let entities: Vec<_> = (3..).zip(styles).map(|(location, style)| Entity { location, length: 1, style }).collect();
    let raster = |color, profile| {
        let page = PAGE;
        RasterFrame { page, bits: 16, pixel_bits: 64, info: 0x1101, color, profile }.write_header().unwrap()
    };
    let favicon = Favicon { data: b"icon", size: [20.0, 24.0], scale: 2.0, allows_svg: true };
    let wallpaper = Wallpaper { data: b"svg", size: [320.0, 480.0], scale: 2.0, pattern: Some(PREVIEW), render: true };
    let text = |format, labels| Request::Text { data: b"text", format, labels }.write().unwrap();
    vec![
        (b'c', contact.write().unwrap()),
        (b't', Text::new("a😀\u{FFFC}b", &runs[1..]).unwrap().write().unwrap()),
        (b't', Text::new("ab", &runs[..1]).unwrap().write().unwrap()),
        (b'i', Inline::new("😀 yyyyyyyyyy", &entities, true).unwrap().write().unwrap()),
        (b'p', PAGE.write().unwrap()),
        (b'r', raster(6, &[])),
        (b'r', raster(RasterFrame::DISPLAY_COLOR, &[9; 32])),
        (b'n', [NaturalFrame::write_header(&PAGE).unwrap(), vec![5; 48]].concat()),
        (b'f', favicon.write().unwrap()),
        (b'g', PREVIEW.write().unwrap()),
        (b'w', wallpaper.write().unwrap()),
        (b'q', text(Format::Html, None)),
        (b'q', text(Format::StreamingMarkdown, Some(LABELS))),
        (b'q', Request::Contact(b"card").write().unwrap()),
    ]
}

fn is_refused(kind: u8, bytes: &[u8]) -> bool {
    answers::answer(kind, bytes) == b"!"
}

#[test]
fn a_whole_record_is_read_and_every_cut_is_refused() {
    for (kind, record) in records() {
        let name = char::from(kind);
        assert!(!is_refused(kind, &record), "{name}");
        assert!(is_refused(kind, &[&record[..], &[0]].concat()), "{name}");
        (0..record.len()).for_each(|count| assert!(is_refused(kind, &record[..count]), "{name} {count}"));
    }
}

#[test]
fn a_changed_byte_never_stops_the_reader() {
    for (kind, record) in records() {
        let mut forged = record.clone();
        for index in 0..record.len() {
            for byte in 0..=u8::MAX {
                forged[index] = byte;
                answers::answer(kind, &forged);
            }
            forged[index] = record[index];
        }
        assert_eq!(forged, record);
    }
}

#[test]
fn every_kind_takes_every_other_record() {
    let records = records();
    for kind in *b"vctimprngfwxjsqaldyk" {
        records.iter().for_each(|(_, record)| drop(answers::answer(kind, record)));
        answers::answer(kind, b"");
    }
}

#[test]
fn a_huge_count_is_refused_before_it_is_believed() {
    let huge = u32::MAX.to_le_bytes();
    for (kind, record) in records() {
        for index in 8..record.len() - 3 {
            let forged = [&record[..index], &huge, &record[index + 4..]].concat();
            answers::answer(kind, &forged);
        }
    }
}

#[test]
fn a_long_card_of_one_repeated_part_is_read_to_its_end() {
    let starts =
        ["", "ORG:", "TEL;", "TEL;TYPE=\"", "ORG;CHARSET=SHIFT_JIS;ENCODING=QUOTED-PRINTABLE:", "N:", "item1."];
    let parts = [
        "\n",
        "\r\n ",
        "=\r\n",
        "=3D",
        ";",
        "\\",
        "\"",
        "A;",
        "TEL:1\r\n",
        "item1.X-ABLabel:a\r\n",
        "BEGIN:VCARD\r\n",
        "\u{301}",
        "\u{200D}",
        "\u{37E}",
    ];
    for start in starts {
        for part in parts {
            let count = (limits::CONTACT_BYTES - 200) / part.len();
            let card = format!("BEGIN:VCARD\r\nVERSION:3.0\r\nN:A\r\n{start}{}\r\nEND:VCARD\r\n", part.repeat(count));
            answers::answer(b'v', card.as_bytes());
        }
    }
}
