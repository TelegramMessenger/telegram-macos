#![forbid(unsafe_code)]

use telegram_export_text::{JsonText, Node, chat_json, chat_page};

fn decode(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn swift_pages() {
    check(include_str!("chat.txt").lines(), chat_page);
}

#[test]
fn swift_records() {
    check(include_str!("records.txt").lines(), chat_json);
}

fn check<'a>(lines: impl Iterator<Item = &'a str>, render: fn(&[u8]) -> Option<Vec<u8>>) {
    for (index, line) in lines.enumerate() {
        let (input, expected) = line.split_once(' ').unwrap();
        let data = render(&decode(input)).unwrap();
        let expected = decode(expected);
        if data != expected {
            let at = data.iter().zip(&expected).position(|(a, b)| a != b).unwrap_or(data.len().min(expected.len()));
            panic!(
                "page {}, at byte {}: {:?} vs {:?}",
                index + 1,
                at,
                String::from_utf8_lossy(&data[at..data.len().min(at + 70)]),
                String::from_utf8_lossy(&expected[at..expected.len().min(at + 70)])
            );
        }
    }
}

fn header() -> Vec<u8> {
    let mut h = vec![0; 23];
    h[4] = 1;
    h
}

#[test]
fn page_breaks_and_refusals() {
    let mut page = header();
    let mut row = vec![0; 8];
    row.extend([1, 1]);
    row.extend(71i32.to_le_bytes());
    row.extend(3u32.to_le_bytes());
    row.extend(b"one");
    let header_len = page.len();
    page.extend(&row);
    for end in 0..page.len() {
        assert_eq!(chat_page(&page[..end]).is_some(), end == header_len);
    }
    page.extend(row.repeat(4999));
    let bytes = chat_page(&page).unwrap();
    let html = std::str::from_utf8(&bytes).unwrap();
    assert_eq!(html.matches("id=\"message71\"").count(), 5000);
    assert!(html.contains("messages2.html"));
    assert!(!html.contains("Previous messages"));
    page.extend(row);
    assert!(chat_page(&page).is_none());
}

#[test]
fn bad_lengths_flags_and_text() {
    let mut data = header();
    data[4] = 9;
    assert!(chat_page(&data).is_none());
    data[4] = 0;
    data[5..9].copy_from_slice(&u32::MAX.to_le_bytes());
    assert!(chat_page(&data).is_none());
    data[5..9].copy_from_slice(&1u32.to_le_bytes());
    data.insert(9, 255);
    assert!(chat_page(&data).is_none());
}

#[test]
fn incomplete_records_and_limit() {
    let mut page = vec![0];
    let mut service = vec![17, 0, 0, 0];
    service.extend([0; 12]);
    service.extend([1, 0, 0, 0, 0]);
    page.extend(&service);
    for n in 2..page.len() {
        assert!(chat_json(&page[..n]).is_none());
    }
    page[0] = 2;
    assert!(chat_json(&page).is_none());
    page[0] = 0;
    for _ in 1..5000 {
        page.extend(&service);
    }
    assert!(chat_json(&page).is_some());
    page.extend(&service);
    assert!(chat_json(&page).is_none());
}

#[test]
fn packed_writer_matches_record_fixtures() {
    for (index, line) in include_str!("records.txt").lines().enumerate() {
        let (input, expected) = line.split_once(' ').unwrap();
        let data = decode(input);
        let mut writer = JsonText::new("");
        if data[0] == 1 { writer.message(&[Node::Object(0)]); }
        writer.clear();
        let mut rest = &data[1..];
        while !rest.is_empty() {
            let count = u32::from_le_bytes(rest[..4].try_into().unwrap()) as usize;
            writer.packed_message(&rest[4..4 + count]).unwrap();
            rest = &rest[4 + count..];
        }
        assert_eq!(writer.bytes(), decode(expected), "record page {}", index + 1);
    }
}

fn field(out: &mut Vec<u8>, text: &str) {
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
}

fn packed_text(text: &str, marks: &[u8]) -> Vec<u8> {
    let mut record = vec![];
    record.extend_from_slice(&1i32.to_le_bytes());
    record.extend_from_slice(&0i32.to_le_bytes());
    field(&mut record, "1970-01-01T00:00:00");
    record.push(0);
    field(&mut record, "A");
    record.extend([0; 7]);
    let mut body = Vec::new();
    field(&mut body, text);
    body.extend_from_slice(marks);
    record.extend_from_slice(&(body.len() as u32).to_le_bytes());
    record.extend_from_slice(&body);
    record.extend([0; 9]);
    record
}

#[test]
fn packed_writer_preserves_current_entity_and_size_behavior() {
    use Node::*;
    let mut split = 0i32.to_le_bytes().to_vec();
    split.extend_from_slice(&1i32.to_le_bytes());
    split.push(0);
    let unknown = [0, 0, 0, 0, 1, 0, 0, 0, 255];
    let large = "Ж🌍".repeat(200_000);
    let cases: [(&str, &[u8], Option<Vec<Node>>); 4] = [
        ("", &split, Some(vec![List(0)])),
        ("👍", &split, Some(vec![List(2), Object(2), Text("type"), Text("bold"), Text("text"), Text("�"),
                                             Object(2), Text("type"), Text("plain"), Text("text"), Text("�")])),
        ("x", &unknown, Some(vec![List(0)])),
        (&large, &[], None),
    ];
    let mut current = JsonText::new("");
    let mut previous = JsonText::new("");
    for (text, marks, runs) in cases {
        let record = packed_text(text, marks);
        current.packed_message(&record).unwrap();
        let mut fields = vec![Object(6 + usize::from(runs.is_some())), Text("id"), Integer(1),
            Text("date"), Text("1970-01-01T00:00:00"), Text("date_unixtime"), Text("0"),
            Text("type"), Text("message"), Text("from"), Text("A"), Text("text"), Text(text)];
        if let Some(runs) = runs { fields.push(Text("text_entities")); fields.extend(runs); }
        previous.message(&fields);
        assert_eq!(current.bytes(), previous.bytes());
    }
}

#[test]
fn truncated_and_trailing_records_do_not_change_the_writer() {
    let record = packed_text("ok", &[]);
    let mut writer = JsonText::new("");
    let before = writer.bytes().to_vec();
    for cut in 0..record.len() {
        assert!(writer.packed_message(&record[..cut]).is_none());
        assert_eq!(writer.bytes(), before);
    }
    let mut trailing = record.clone();
    trailing.push(0);
    assert!(writer.packed_message(&trailing).is_none());
    assert_eq!(writer.bytes(), before);
    writer.packed_message(&record).unwrap();
    let mut expected = JsonText::new("");
    expected.packed_message(&record).unwrap();
    assert_eq!(writer.bytes(), expected.bytes());
}
