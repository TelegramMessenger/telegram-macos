#![forbid(unsafe_code)]

use telegram_export_text::{JsonText, Node, chat_json, chat_media, chat_message, chat_page};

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

fn stream_header(limit: u64) -> Vec<u8> {
    let mut packet = limit.to_le_bytes().to_vec();
    field(&mut packet, "A & <B>");
    packet.push(0);
    packet.extend(0i64.to_le_bytes());
    field(&mut packet, "A");
    packet.push(0);
    packet
}

fn service_row(timestamp: i32, day: &str, id: Option<i32>, html: &str) -> Vec<u8> {
    let mut row = vec![1];
    row.extend(timestamp.to_le_bytes());
    field(&mut row, day);
    row.push(u8::from(id.is_some()));
    if let Some(id) = id { row.extend(id.to_le_bytes()); }
    field(&mut row, html);
    row
}

fn message_payload(id: i32, date: &str, bot: Option<&str>, reply: u8, reply_id: i32, page: Option<u32>, text: &str) -> Vec<u8> {
    let mut row = id.to_le_bytes().to_vec();
    field(&mut row, "A");
    row.extend(0i64.to_le_bytes());
    field(&mut row, "A");
    row.push(0);
    field(&mut row, date);
    field(&mut row, "12:00");
    row.extend([0, u8::from(bot.is_some())]);
    if let Some(bot) = bot { field(&mut row, bot); }
    row.extend([0, reply]);
    if reply == 2 {
        row.extend(reply_id.to_le_bytes());
        if let Some(page) = page { row.extend(page.to_le_bytes()); }
    }
    row.extend(0u32.to_le_bytes());
    field(&mut row, text);
    row.push(0);
    row.extend(0u32.to_le_bytes());
    row
}

fn message_row(id: i32, timestamp: i32, day: &str, author: Option<i64>, bot: Option<&str>, reply: u8, reply_id: i32, text: &str) -> Vec<u8> {
    let mut row = vec![2];
    row.extend(timestamp.to_le_bytes());
    field(&mut row, day);
    row.push(u8::from(author.is_some()));
    if let Some(author) = author { row.extend(author.to_le_bytes()); }
    row.extend(message_payload(id, "12:00:00", bot, reply, reply_id, None, text));
    row
}

fn stream_pages(rows: &[Vec<u8>], limit: u64) -> Vec<Vec<u8>> {
    let mut writer = telegram_export_text::ChatStream::open(&stream_header(limit)).unwrap();
    let mut pages = vec![writer.step(&[0]).unwrap()];
    for row in rows {
        let bytes = writer.step(row).unwrap();
        let body = if bytes[0] == 0 {
            let page = u32::from_le_bytes(bytes[1..5].try_into().unwrap()) as usize;
            assert_eq!(page, pages.len());
            let footer_len = u32::from_le_bytes(bytes[5..9].try_into().unwrap()) as usize;
            pages.last_mut().unwrap().extend(&bytes[9..9 + footer_len]);
            pages.push(Vec::new());
            &bytes[9 + footer_len..]
        } else {
            &bytes
        };
        pages.last_mut().unwrap().extend(body);
    }
    pages.last_mut().unwrap().extend(writer.step(&[3]).unwrap());
    pages
}

#[test]
fn streamed_pages_keep_exact_header_divider_service_and_footer_bytes() {
    use telegram_export_text::{chat_footer, chat_header, chat_service};
    let header = chat_header("A & <B>", None, 0, "A", None);
    let divider = chat_service(None, "D &amp; &lt;E&gt;");
    let rows: Vec<_> = (0..10001).map(|id| service_row(0, "D & <E>", Some(id), "Ж 🌍")).collect();
    for count in [0usize, 1, 4999, 5000, 5001, 10001] {
        let pages = stream_pages(&rows[..count], 5000);
        let expected_count = count.div_ceil(5000).max(1);
        assert_eq!(pages.len(), expected_count);
        for (page, actual) in pages.iter().enumerate() {
            let mut expected = header.clone();
            let start = page * 5000;
            let end = (start + 5000).min(count);
            if start < end { expected.extend(&divider); }
            for id in start..end { expected.extend(chat_service(Some(id as i32), "Ж 🌍")); }
            expected.extend(chat_footer(page as u64, page + 1 < expected_count));
            assert_eq!(*actual, expected);
        }
    }
}

#[test]
fn streamed_group_and_reply_bytes_match_the_previous_renderer() {
    use telegram_export_text::{chat_footer, chat_header, chat_message, chat_service};
    // Each expected join and reply location is explicit (not a copy of the state algorithm).
    let cases = [
        (1, 0, "D", Some(7), Some("é"), 0, 0, false, 0),
        (2, 899, "D", Some(7), Some("e\u{301}"), 2, 1, true, 0),
        (3, 1799, "D", Some(7), Some("é"), 2, 999, false, 0),
        (4, 1798, "D", Some(7), Some("é"), 2, 4, true, 0),
        (5, 1800, "D", Some(7), None, 1, 0, false, 1),
        (6, 1801, "D", Some(7), Some(""), 2, 2, false, 0),
        (1, 1802, "E", Some(7), Some(""), 2, 1, false, 1),
        (7, 1803, "E", None, Some(""), 2, 1, false, 1),
        (8, 1804, "E", None, Some(""), 2, 1, false, 1),
    ];
    let rows: Vec<_> = cases.iter().map(|&(id, ts, day, author, bot, kind, reply, _, _)| {
        message_row(id, ts, day, author, bot, kind, reply, "<b>Ж🌍</b>")
    }).collect();
    let pages = stream_pages(&rows, 4);
    let mut expected = Vec::new();
    for page in 0..3 {
        let mut bytes = chat_header("A & <B>", None, 0, "A", None);
        let mut last_day = "";
        for &(id, _, day, _, bot, kind, reply, joined, target) in &cases[page * 4..((page + 1) * 4).min(cases.len())] {
            if day != last_day {
                bytes.extend(chat_service(None, day));
                last_day = day;
            }
            let packet = message_payload(id, &format!("{day}, 12:00:00"), bot, kind, reply, Some(target), "<b>Ж🌍</b>");
            bytes.extend(chat_message(&packet, page as u64, joined).unwrap());
        }
        bytes.extend(chat_footer(page as u64, page != 2));
        expected.push(bytes);
    }
    assert_eq!(pages, expected);
}

#[test]
fn streamed_malformed_rows_leave_state_unchanged() {
    let mut writer = telegram_export_text::ChatStream::open(&stream_header(1)).unwrap();
    let first = service_row(0, "D", Some(1), "line");
    writer.step(&first).unwrap();
    let next = message_row(2, 1, "D", Some(7), None, 2, 1, "reply");
    for end in 0..next.len() {
        assert!(writer.step(&next[..end]).is_none(), "accepted prefix {end}");
    }
    let mut trailing = next.clone();
    trailing.push(0);
    assert!(writer.step(&trailing).is_none());
    let mut baseline = telegram_export_text::ChatStream::open(&stream_header(1)).unwrap();
    baseline.step(&first).unwrap();
    assert_eq!(writer.step(&next), baseline.step(&next));
    assert_eq!(writer.step(&[3]), baseline.step(&[3]));
}

#[test]
fn a_reply_link_opens_the_page_of_the_target_message() {
    let day = "14 November 2023";
    let reply = |id| message_row(id, 0, day, None, None, 2, 1, "");
    let pages = stream_pages(&[service_row(0, day, Some(1), "Service"), reply(2), reply(3)], 2);
    let [first, second] = [0, 1].map(|page| std::str::from_utf8(&pages[page]).unwrap());
    assert!(first.contains("<a href=\"#go_to_message1\" onclick=\"return GoToMessage(1)\">this message</a>"));
    assert!(second.contains("<a href=\"messages.html#go_to_message1\">this message</a>"));
}

#[test]
fn animated_stickers_show_their_preview_image() {
    let sticker = |name: &str, preview: Option<&str>| {
        let mut media = vec![0, 4, 1];
        field(&mut media, name);
        media.push(u8::from(preview.is_some()));
        if let Some(preview) = preview {
            field(&mut media, preview);
        }
        for side in [512_i64; 2] {
            media.push(1);
            media.extend(side.to_le_bytes());
        }
        media.push(0);
        String::from_utf8(telegram_export_text::chat_media(&media).unwrap()).unwrap()
    };
    for (name, wrap, image) in [
        ("stickers/a.tgs", "sticker_file_wrap", "thumbs/a.jpg"),
        ("stickers/b.webm", "sticker_wrap", "thumbs/b.jpg"),
        ("stickers/c.webp", "sticker_wrap", "stickers/c.webp"),
    ] {
        let preview = format!("thumbs/{}.jpg", &name[9..10]);
        let html = sticker(name, Some(&preview));
        let start = format!("<a class=\"{wrap} clearfix pull_left\" href=\"{name}\"><img class=\"sticker\" src=\"{image}\"");
        assert!(html.contains(&start), "{html}");
    }
    let html = sticker("stickers/d.tgs", None);
    assert!(html.contains("href=\"stickers/d.tgs\"") && !html.contains("src=\"stickers/d.tgs\""), "{html}");
}

#[test]
fn texts_beside_the_pages_own_words_keep_their_own_direction() {
    let mut poll = vec![0, 10];
    field(&mut poll, "מה עדיף?");
    field(&mut poll, "12 votes");
    poll.extend([0, 1]);
    poll.extend(1u32.to_le_bytes());
    field(&mut poll, "קפה");
    field(&mut poll, "7 votes");
    let html = String::from_utf8(chat_media(&poll).unwrap()).unwrap();
    assert!(html.contains("<bdi>מה עדיף?</bdi>"), "{html}");
    assert!(html.contains("- <bdi>קפה</bdi> <span class=\"details\">7 votes</span>"), "{html}");

    let mut list = vec![0, 11];
    field(&mut list, "רשימה");
    list.extend(1u32.to_le_bytes());
    field(&mut list, "חלב (2)");
    list.push(0);
    let html = String::from_utf8(chat_media(&list).unwrap()).unwrap();
    assert!(html.contains("&#9744; <bdi>חלב (2)</bdi>"), "{html}");

    let mut message = 1i32.to_le_bytes().to_vec();
    field(&mut message, "דוד (HR)");
    message.extend(0i64.to_le_bytes());
    field(&mut message, "ד");
    message.push(0);
    field(&mut message, "1 January 2027");
    field(&mut message, "12:00");
    message.push(0);
    for value in ["gif", "محمد (تهران)"] {
        message.push(1);
        field(&mut message, value);
    }
    message.push(0);
    message.extend(0u32.to_le_bytes());
    field(&mut message, "");
    message.push(0);
    message.extend(0u32.to_le_bytes());
    let html = String::from_utf8(chat_message(&message, 0, false).unwrap()).unwrap();
    assert!(html.contains("<bdi>דוד (HR)</bdi> <span class=\"details\">via @gif</span>"), "{html}");
    assert!(html.contains("Forwarded from <bdi>محمد (تهران)</bdi></div>"), "{html}");
}
