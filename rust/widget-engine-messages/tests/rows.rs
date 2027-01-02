use telegram_widget_engine_messages::{Event, row};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn event(kind: u16, body: &[u8]) -> Option<Vec<u8>> {
    row::event(&[&kind.to_be_bytes()[..], body].concat())
}

fn reply(kind: u8, body: &[u8]) -> Option<Vec<u8>> {
    row::reply(&[&[kind][..], body].concat())
}

fn answer(kind: u16, body: &[u8]) -> Option<Vec<u8>> {
    match kind {
        0 => row::input(body),
        21..=23 => reply((kind - 21) as u8, body),
        _ => event(kind, body),
    }
}

#[test]
fn every_recorded_message_has_a_row_and_no_cut_or_longer_one_has() {
    for line in include_str!("swift.txt").lines() {
        let (kind, hex) = line.split_once('|').unwrap();
        let (kind, mut body) = (kind.parse::<u16>().unwrap(), bytes(hex));
        assert!(answer(kind, &body).is_some(), "{line}");
        for end in 0..body.len() {
            assert_eq!(answer(kind, &body[..end]), None, "{line}");
        }
        body.push(0);
        assert_eq!(answer(kind, &body), None, "{line}");
    }
}

#[test]
fn rows_hold_numbers_and_places_in_the_same_bytes() {
    let activation = [5, 0, 0, 0, 2, b'{', b'}', 0, 0, 0, 0, 0, 0, 0, 3];
    assert_eq!(row::input(&activation), Some(words(&[5, 5, 2, 3, 0])));
    let theme = [9, 0, 0, 0, 1, b't', 0, 0, 0, 1, 0, 0, 0, 1, b'k', 0, 0, 0, 2, b'v', b'w'];
    assert_eq!(row::input(&theme), Some(words(&[9, 5, 1, 1, 14, 1, 19, 2])));
    let data = [11, 0, 1, 0, 0, 0, 3, 0xef, 0xbb, 0xbf];
    assert_eq!(row::input(&data), Some(words(&[11, 0, 1, 7, 3])));
    let ops = [0, 0, 0, 2, b'[', b']', 1, 0, 0, 0, 1, 9];
    assert_eq!(event(3, &ops), Some(words(&[3, 4, 2, 1, 11, 1])));
    let request = [255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 1, b'd', 1];
    assert_eq!(event(13, &request), Some(words(&[13, u32::MAX, u32::MAX, 12, 1, 1])));
    assert_eq!(reply(2, &[0, 0, 0, 1, b'x', 0]), Some(words(&[4, 1, 0])));
    assert_eq!(reply(0, &[1]), Some(words(&[1])));
}

#[test]
fn unknown_and_empty_messages_have_no_row() {
    assert_eq!(row::input(&[]), None);
    assert_eq!(row::input(&[0]), None);
    assert_eq!(row::input(&[19]), None);
    assert_eq!(event(0, &[]), None);
    assert_eq!(event(21, &[]), None);
    assert_eq!(event(100, &[]), None);
    assert_eq!(row::event(&[0]), None);
    assert_eq!(row::reply(&[]), None);
    assert_eq!(reply(3, &[1]), None);
}

#[test]
fn empty_texts_and_byte_order_marks_have_places_a_reader_can_slice() {
    let first = [11, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, b'p'];
    assert_eq!(row::input(&first), Some(words(&[11, 1, 0, 0, 1, 11, 1])));
    let last = [11, 1, 0, 0, 0, 1, b'c', 1, 0, 0, 0, 0];
    assert_eq!(row::input(&last), Some(words(&[11, 1, 6, 1, 1, 0, 0])));
    let after_mark = [11, 1, 0, 0, 0, 3, 0xef, 0xbb, 0xbf, 1, 0, 0, 0, 0];
    assert_eq!(row::input(&after_mark), Some(words(&[11, 1, 6, 3, 1, 0, 0])));
    let only_mark = [4, 0, 0, 0, 3, 0xef, 0xbb, 0xbf];
    assert_eq!(row::input(&only_mark), Some(words(&[4, 5, 3])));
    assert_eq!(row::reply(&[1, 1, 0, 0, 0, 0]), Some(words(&[1, 0, 0])));
    assert_eq!(event(9, &[0, 0, 0, 0, 0, 0, 0, 0]), Some(words(&[9, 0, 0, 0, 0])));
}

#[test]
fn a_callback_payload_is_limited_to_32_mib_together() {
    const LIMIT: usize = 32 << 20;
    let (large, one, two) = (vec![b'a'; LIMIT - 1], [b'b'], [b'b'; 2]);
    let text = std::str::from_utf8(&large).unwrap();
    let decodes = |event: Event| {
        let (kind, body) = event.encode().unwrap();
        Event::decode(kind, &body).is_some()
    };
    assert!(decodes(Event::Ops(text, Some(&one))));
    assert!(!decodes(Event::Ops(text, Some(&two))));
    assert!(decodes(Event::BinaryOps(&large, &one, None)));
    assert!(decodes(Event::BinaryOps(&large, &[], Some(&one))));
    assert!(!decodes(Event::BinaryOps(&large, &one, Some(&one))));
    assert!(!decodes(Event::BinaryOps(&large, &two, None)));
}
