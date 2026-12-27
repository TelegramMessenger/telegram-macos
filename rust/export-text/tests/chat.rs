#![forbid(unsafe_code)]

use telegram_export_text::{chat_json, chat_page};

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
