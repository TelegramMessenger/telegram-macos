#![forbid(unsafe_code)]

use telegram_export_text::rich_bodies;

fn decode(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn swift_rich_messages() {
    for (i, line) in include_str!("rich.txt").lines().enumerate() {
        let mut fields = line.split_whitespace().map(decode);
        let input = fields.next().unwrap();
        let page = rich_bodies(&input).unwrap();
        let ranges = page.messages[0].as_ref().unwrap();
        assert_eq!(&page.bytes[ranges.html.clone()], fields.next().unwrap(), "HTML line {}", i + 1);
        assert_eq!(&page.bytes[ranges.text.clone()], fields.next().unwrap(), "text line {}", i + 1);
        for caption in &page.captions[ranges.media.clone()] {
            let text = fields.next().unwrap();
            let credit = fields.next().unwrap();
            if text.is_empty() && credit.is_empty() {
                assert!(caption.is_none());
            } else {
                let c = caption.as_ref().unwrap();
                assert_eq!(&page.bytes[c.text.clone()], text);
                assert_eq!(&page.bytes[c.credit.clone()], credit);
            }
        }
        assert!(fields.next().is_none());
    }
}

fn record(data: &[u8]) -> Vec<u8> {
    let mut bytes = (data.len() as u32).to_le_bytes().to_vec();
    bytes.extend_from_slice(data);
    bytes
}

#[test]
fn every_cut_and_a_bad_middle_message() {
    let mut body = vec![1, 1, 0, 0, 0, b'M'];
    body.extend(record(b"file"));
    body.extend([b't', 1, 0, 0, 0, b'a', b'0']);
    let mut page = record(&body);
    for end in 0..body.len() {
        page.extend(record(&body[..end]));
    }
    page.extend(record(&body));
    let result = rich_bodies(&page).unwrap();
    assert_eq!(result.messages.len(), body.len() + 2);
    assert!(result.messages[1..=body.len()].iter().all(Option::is_none));
    assert_eq!(result.messages[0].as_ref().unwrap().media, 0..1);
    let last = result.messages.last().unwrap().as_ref().unwrap();
    assert_eq!(last.media, 1..2);
    assert_eq!(&result.bytes[last.text.clone()], b"a");
    assert_eq!(result.captions.len(), 2);
    assert!(rich_bodies(&page[..page.len() - 1]).is_none());
}

#[test]
fn limits_and_unknown_tags() {
    let mut body = vec![1, 1, 0, 0, 0, b'P'];
    body.extend([b'b'; 33]);
    body.push(b'0');
    let mut page = record(&body);
    body.remove(6);
    page.extend(record(&body));
    page.extend(record(&[1, 1, 0, 0, 0, b'?']));
    let mut large = vec![1];
    large.extend(32769u32.to_le_bytes());
    large.extend([b'-'; 32769]);
    page.extend(record(&large));
    let result = rich_bodies(&page).unwrap();
    assert!(result.messages[0].is_none());
    assert!(result.messages[1].is_some());
    assert!(result.messages[2].is_none());
    assert!(result.messages[3].is_none());
}

#[test]
fn nested_lists_keep_media_order_and_original_numbers() {
    let mut body = vec![1, 1, 0, 0, 0, b'L', 1, 3, 0, 0, 0, 0, 2];
    body.extend(record(b"007"));
    body.extend([2, 2, 0, 0, 0]);
    for label in [b"one", b"two"] {
        body.extend([b'M', 0, 0, 0, 0, b't']);
        body.extend(record(label));
        body.push(b'0');
    }
    body.extend([1, 0, 0, 0, 0, 0, b't']);
    body.extend(record(b"three"));
    let page = rich_bodies(&record(&body)).unwrap();
    let ranges = page.messages[0].as_ref().unwrap();
    assert_eq!(&page.bytes[ranges.text.clone()], "007. ☑ one\n  two\n3. three".as_bytes());
    assert!(page.bytes[ranges.html.clone()].starts_with(b"<ol>\n<li value=\"7\">&#9745; "));
    assert_eq!(ranges.media, 0..2);
    for (caption, value) in page.captions.iter().zip([b"one", b"two"]) {
        assert_eq!(&page.bytes[caption.as_ref().unwrap().text.clone()], value);
    }
}
