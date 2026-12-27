#![forbid(unsafe_code)]

use telegram_export_text::{BodyFormat, JsonText, Marks, Node, escape, message_bodies};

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

const KINDS: [(u8, &str, &str, &str); 9] = [
    (0, "bold", "<strong>", "</strong>"),
    (1, "italic", "<em>", "</em>"),
    (2, "underline", "<u>", "</u>"),
    (3, "strikethrough", "<s>", "</s>"),
    (10, "email", "mailto:", "</a>"),
    (11, "phone", "tel:", "</a>"),
    (12, "mention", "https://t.me/", "</a>"),
    (16, "bank_card", "", ""),
    (18, "plain", "", ""),
];

fn plain_bodies(text: &str, marks: &[(i32, i32, usize)]) -> (Vec<u8>, Option<Vec<u8>>) {
    let units: Vec<u16> = text.encode_utf16().collect();
    let place = |at: i32| (at.max(0) as usize).min(units.len());
    let marks: Vec<_> = marks.iter().map(|&(from, to, kind)| (place(from), place(to), KINDS[kind])).collect();
    let mut cuts = vec![0, units.len()];
    cuts.extend(marks.iter().filter(|mark| mark.0 < mark.1).flat_map(|mark| [mark.0, mark.1]));
    cuts.sort_unstable();
    cuts.dedup();
    let is_split = cuts.iter().any(|&at| units.get(at).is_some_and(|unit| (0xdc00..0xe000).contains(unit)));
    let mut html = Vec::new();
    let mut runs = Vec::new();
    for cut in cuts.windows(2) {
        let mut active = marks.iter().filter(|mark| mark.0 <= cut[0] && cut[1] <= mark.1);
        let mut closes = Vec::new();
        for &(from, to, (kind, _, open, close)) in active.clone() {
            if matches!(kind, 10..=12) {
                let whole = String::from_utf16_lossy(&units[from..to]);
                let whole = if kind == 11 { whole.replace(' ', "") } else { whole };
                let whole = if kind == 12 && whole.starts_with('@') { &whole[1..] } else { &whole };
                html.extend(b"<a href=\"");
                html.extend_from_slice(&escape(&format!("{open}{whole}"), Marks::Attribute));
                html.extend(b"\">");
            } else {
                html.extend(open.as_bytes());
            }
            closes.push(close);
        }
        let piece = String::from_utf16_lossy(&units[cut[0]..cut[1]]);
        html.extend_from_slice(&escape(&piece, Marks::Lines));
        closes.iter().rev().for_each(|close| html.extend(close.as_bytes()));
        runs.push((piece, active.next_back().map_or("plain", |mark| mark.2.1)));
    }
    if marks.is_empty() || is_split {
        return (html, (!is_split).then(Vec::new));
    }
    let mut nodes = vec![Node::List(runs.len())];
    for (piece, name) in &runs {
        nodes.extend([Node::Object(2), Node::Text("text"), Node::Text(piece), Node::Text("type"), Node::Text(name)]);
    }
    let mut json = JsonText::new("");
    let start = json.bytes().len();
    json.section("x", &nodes);
    let json = str::from_utf8(&json.bytes()[start..]).unwrap();
    (html, Some(json[json.find('[').unwrap()..].into()))
}

#[test]
fn every_place_of_a_mark_is_found() {
    const PARTS: [&str; 18] = [
        "a",
        "word ",
        "\n",
        "\r",
        "\r\n",
        "&",
        "<",
        "\"",
        "'",
        "/",
        "@",
        " ",
        "\u{44f}",
        "\u{4f60}",
        "\u{1f44d}",
        "\u{1f600}\u{1f600}",
        "\u{2028}",
        "an ordinary part of a message that is longer than one block ",
    ];
    let mut state = 1_u64;
    let mut next = |count: usize| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 33) as usize % count
    };
    let mut refused = 0;
    let mut page = Vec::new();
    let mut expected = Vec::new();
    for _ in 0..4000 {
        let text: String = (0..next(24)).map(|_| PARTS[next(PARTS.len())]).collect();
        let length = text.encode_utf16().count();
        let marks: Vec<(i32, i32, usize)> = (0..next(6))
            .map(|_| match next(40) {
                0 => (i32::MIN, i32::MAX, next(KINDS.len())),
                _ => (next(length + 3) as i32 - 1, next(length + 3) as i32 - 1, next(KINDS.len())),
            })
            .collect();
        let mut row = record(text.as_bytes());
        for &(from, to, kind) in &marks {
            row.extend(from.to_le_bytes());
            row.extend(to.to_le_bytes());
            row.push(KINDS[kind].0);
        }
        page.extend(record(&row));
        expected.push(plain_bodies(&text, &marks));
    }
    let html = message_bodies(&page, BodyFormat::Html).unwrap();
    let json = message_bodies(&page, BodyFormat::Json).unwrap();
    let both = message_bodies(&page, BodyFormat::Both).unwrap();
    for (index, (plain_html, plain_json)) in expected.iter().enumerate() {
        let ranges = html.messages[index].as_ref().unwrap();
        assert_eq!(&html.bytes[ranges.html.clone()], plain_html, "message {index}");
        assert!(ranges.json.is_empty());
        let Some(plain_json) = plain_json else {
            refused += 1;
            assert!(json.messages[index].is_none() && both.messages[index].is_none(), "message {index}");
            continue;
        };
        let ranges = json.messages[index].as_ref().unwrap();
        assert_eq!(&json.bytes[ranges.json.clone()], plain_json, "message {index}");
        assert!(ranges.html.is_empty());
        let ranges = both.messages[index].as_ref().unwrap();
        assert_eq!(&both.bytes[ranges.html.clone()], plain_html, "message {index}");
        assert_eq!(&both.bytes[ranges.json.clone()], plain_json, "message {index}");
    }
    assert!((100..2000).contains(&refused), "{refused}");
}

#[test]
fn an_emoji_is_counted_after_any_number_of_letters() {
    for count in 0..600 {
        let text = format!("{}\u{1f44d}b", "a".repeat(count));
        let from = count as i32 + 2;
        let mut row = record(text.as_bytes());
        row.extend(from.to_le_bytes());
        row.extend((from + 1).to_le_bytes());
        row.push(0);
        let (html, json) = plain_bodies(&text, &[(from, from + 1, 0)]);
        let result = message_bodies(&record(&row), BodyFormat::Both).unwrap();
        let ranges = result.messages[0].as_ref().unwrap();
        assert_eq!(&result.bytes[ranges.html.clone()], html, "{count} letters");
        assert_eq!(&result.bytes[ranges.json.clone()], json.unwrap(), "{count} letters");
    }
}
