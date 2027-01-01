#![forbid(unsafe_code)]

use telegram_export_text::{BodyFormat, message_bodies, single_message_html};

fn decode(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn recorded_messages() {
    for (i, line) in include_str!("bodies.txt").lines().enumerate() {
        let mut fields = line.split_whitespace();
        let data = decode(fields.next().unwrap());
        let html = decode(fields.next().unwrap());
        let json = fields.next().unwrap();
        let result = message_bodies(&data, BodyFormat::Both).unwrap();
        if json == "!" {
            assert!(result.messages[0].is_none());
            assert!(result.bytes.is_empty());
            assert_eq!(message_bodies(&data, BodyFormat::Html).unwrap().bytes, html, "HTML line {}", i + 1);
        } else {
            let item = result.messages[0].as_ref().unwrap();
            assert_eq!(&result.bytes[item.html.clone()], html, "HTML line {}", i + 1);
            assert_eq!(&result.bytes[item.json.clone()], decode(json), "JSON line {}", i + 1);
        }
    }
}

fn record(data: &[u8]) -> Vec<u8> {
    let mut bytes = (data.len() as u32).to_le_bytes().to_vec();
    bytes.extend_from_slice(data);
    bytes
}

#[test]
fn formatting_a_custom_emoji_keeps_its_document_in_json() {
    for styles in [&[0][..], &[1], &[2], &[3], &[4], &[5], &[0, 1, 4]] {
        for index in 0..=styles.len() {
            let mut order = styles.to_vec();
            order.insert(index, 17);
            let mut body = record("is 🧪!".as_bytes());
            for tag in order {
                body.extend(3i32.to_le_bytes());
                body.extend(5i32.to_le_bytes());
                body.push(tag);
                if tag == 17 {
                    body.extend(77i64.to_le_bytes());
                }
            }
            let mut row = 1i32.to_le_bytes().to_vec();
            row.extend(0i32.to_le_bytes());
            row.extend(record(b"1970-01-01T00:00:00"));
            row.push(0);
            row.extend(record(b"Ada"));
            row.extend([0; 7]);
            row.extend(record(&body));
            row.extend([0; 9]);
            let mut writer = telegram_export_text::JsonText::new("");
            writer.clear();
            writer.packed_message(&row).unwrap();
            let page = message_bodies(&record(&body), BodyFormat::Json).unwrap();
            for output in [writer.bytes(), &page.bytes] {
                let json = std::str::from_utf8(output).unwrap();
                let mut documents = json.split('}').filter(|part| part.contains("\"document_id\""));
                let emoji = documents.next().expect("missing custom emoji document");
                assert!(emoji.contains("\"document_id\" : 77"));
                assert!(emoji.contains("\"text\" : \"🧪\""));
                assert!(emoji.contains("\"type\" : \"custom_emoji\""));
                assert!(documents.next().is_none());
            }
        }
    }
}

fn named_link(target: &str) -> Vec<u8> {
    let label = b"Open the agenda";
    let mut row = record(label);
    row.extend(0_i32.to_le_bytes());
    row.extend((label.len() as i32).to_le_bytes());
    row.push(8);
    row.extend(record(target.as_bytes()));
    row
}

#[test]
fn named_links_without_a_scheme_open_the_website() {
    for target in ["t.me/telegram/123", "telegram.org", "www.wikipedia.org/?search=Telegram&lang=en#top"] {
        let row = named_link(target);
        let escaped = target.replace('&', "&amp;");
        let expected = format!(r#"<a href="https://{escaped}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&row).unwrap()).unwrap(), expected);
        let batch = message_bodies(&record(&row), BodyFormat::Html).unwrap();
        assert_eq!(String::from_utf8(batch.bytes).unwrap(), expected);
    }
}

#[test]
fn named_links_to_a_host_with_a_port_open_the_website() {
    for target in ["example.com:8080/wiki", "nas.example.org:5001", "192.168.1.20:8123?view=home"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["example.com:", "example.com:80a", "example.com:javascript", "javascript:1", "java.script:alert(1)"] {
        let html = String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap();
        assert_eq!(html, "Open the agenda", "{target}");
    }
}

#[test]
fn named_links_to_a_host_with_combining_signs_or_an_underscore_open_the_website() {
    for target in ["हिन्दी.भारत/समाचार", "ผู้ซื้อ.ไทย", "cafe\u{301}.example", "my_shop.example.com/sale", "हिन्दी.भारत:8080"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["हिन्दी/समाचार.html", "../agenda.html", "./agenda.html"] {
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
}

#[test]
fn named_links_recognize_the_domain_separators_of_east_asian_keyboards() {
    for target in ["例え。テスト/記事", "example．com:8443/news", "example｡com?q=1"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["docs/例え。テスト", "example。。com", "。/index.html"] {
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
}

#[test]
fn named_links_keep_explicit_schemes_and_relative_targets() {
    for target in [
        "http://telegram.org/blog",
        "tg://resolve?domain=telegram",
        "mailto:info@example.org",
        "docs/agenda.html",
        "#agenda",
    ] {
        let row = named_link(target);
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&row).unwrap()).unwrap(), expected);
    }
}

#[test]
fn html_keeps_tabs_in_a_pasted_spreadsheet_row() {
    let row = record(b"Item\tOwner\nBudget\tMaya & Sam");
    let html = single_message_html(&row).unwrap();
    assert_eq!(
        std::str::from_utf8(&html).unwrap(),
        "<span style=\"white-space: break-spaces\">Item\tOwner<br>Budget\tMaya &amp; Sam</span>"
    );
    assert_eq!(message_bodies(&record(&row), BodyFormat::Html).unwrap().bytes, html);
}

#[test]
fn html_keeps_agenda_indentation_across_a_style_boundary() {
    let mut row = record(b"Planning\n  Owner: Maya");
    row.extend(10i32.to_le_bytes());
    row.extend(17i32.to_le_bytes());
    row.push(0);
    let html = single_message_html(&row).unwrap();
    assert_eq!(
        std::str::from_utf8(&html).unwrap(),
        concat!(
            "<span style=\"white-space: break-spaces\">Planning<br> </span>",
            "<strong><span style=\"white-space: break-spaces\"> Owner:</span></strong>",
            "<span style=\"white-space: break-spaces\"> Maya</span>"
        )
    );
    assert_eq!(message_bodies(&record(&row), BodyFormat::Html).unwrap().bytes, html);
}

#[test]
fn refusal_does_not_remove_other_messages() {
    let first = record(&record(b"a&b"));
    let last = record(&record(b"tag"));
    let mut damaged = record(b"ABC");
    damaged.extend([0; 8]);
    damaged.push(255);
    let input = [first, record(&damaged), record(&record(&[255])), last].concat();
    let result = message_bodies(&input, BodyFormat::Both).unwrap();
    assert_eq!(result.messages.len(), 4);
    assert_eq!(result.messages[0].as_ref().unwrap().html, 0..7);
    assert!(result.messages[1].is_none());
    assert!(result.messages[2].is_none());
    assert_eq!(result.messages[3].as_ref().unwrap().html, 7..10);
    assert_eq!(result.bytes, b"a&amp;btag");
    assert!(message_bodies(&input[..input.len() - 1], BodyFormat::Both).is_none());
}

#[test]
fn page_and_record_limits() {
    let frame = record(&record(b"&"));
    let mut page = frame.repeat(5000);
    assert_eq!(message_bodies(&page, BodyFormat::Html).unwrap().bytes, b"&amp;".repeat(5000));
    page.extend(frame);
    assert!(message_bodies(&page, BodyFormat::Html).is_none());
    let mut row = record(b"hi");
    row.extend([0; 9].repeat(4097));
    assert!(message_bodies(&record(&row), BodyFormat::Json).unwrap().messages[0].is_none());
    let huge = record(&record(&vec![0; 1 << 20]));
    assert!(message_bodies(&huge, BodyFormat::Html).unwrap().messages[0].is_none());
}

#[test]
fn rejects_a_repeated_long_link_without_leaking_partial_output() {
    let mut row = record(&[b'a'; 64]);
    row.extend(0_i32.to_le_bytes());
    row.extend(64_i32.to_le_bytes());
    row.push(8);
    row.extend(record(&vec![b'a'; 80_000]));
    for i in 1_i32..64 {
        row.extend(i.to_le_bytes());
        row.extend(64_i32.to_le_bytes());
        row.push(0);
    }
    let input = [record(&row), record(&record(b"next"))].concat();
    let result = message_bodies(&input, BodyFormat::Both).unwrap();
    assert!(result.messages[0].is_none());
    assert_eq!(result.messages[1].as_ref().unwrap().html, 0..4);
    assert_eq!(result.bytes, b"next");
}
