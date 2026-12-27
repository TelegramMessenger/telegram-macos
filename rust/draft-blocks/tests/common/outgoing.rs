use std::fmt::Write;
use telegram_draft_blocks::outgoing::{Kind, Part, compose};

pub struct Record {
    end: u32,
    kind: u8,
    flags: u8,
}

pub fn load(line: &str) -> (Vec<u8>, Vec<Record>, &str) {
    let (hex, rest) = line.split_once('|').unwrap();
    let (parts, expected) = rest.split_once('|').unwrap();
    let bytes = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
    let records = parts
        .split_whitespace()
        .map(|p| {
            let mut v = p.split(',');
            Record {
                kind: v.next().unwrap().parse().unwrap(),
                end: v.next().unwrap().parse().unwrap(),
                flags: v.next().unwrap().parse().unwrap(),
            }
        })
        .collect();
    (bytes, records, expected)
}

pub fn assemble(bytes: &[u8], records: &[Record]) -> (String, Vec<[u32; 4]>) {
    let parts: Vec<_> = records
        .iter()
        .map(|&Record { kind, end, flags }| match kind {
            0 => Part::Paragraph,
            1 => Part::Run { end, flags: flags & 63, emoji: flags & 128 != 0, link: flags & 64 != 0 },
            2 => Part::Code { end },
            3 | 4 => Part::Quote { collapsed: kind == 4 },
            5 => Part::EndQuote,
            _ => panic!("unknown part"),
        })
        .collect();
    let message = compose(bytes, &parts).unwrap();
    let spans = message
        .attributes
        .into_iter()
        .map(|a| {
            let (kind, index) = match a.kind {
                Kind::Style(style) => (style as u32, 0),
                Kind::Link(i) => (6, i),
                Kind::Emoji(i) => (7, i),
                Kind::Pre(i) => (8, i),
                Kind::Quote(collapsed) => (9 + u32::from(collapsed), 0),
            };
            [a.range.start, a.range.end, kind, index]
        })
        .collect();
    (message.text, spans)
}

pub fn describe((text, spans): (String, Vec<[u32; 4]>)) -> String {
    let mut result = String::new();
    for b in text.bytes() {
        write!(result, "{b:02x}").unwrap();
    }
    result.push('|');
    for (i, [start, end, kind, index]) in spans.into_iter().enumerate() {
        if i != 0 {
            result.push(' ');
        }
        write!(result, "{start},{end},{kind},{index}").unwrap();
    }
    result
}
