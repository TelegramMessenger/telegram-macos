#![forbid(unsafe_code)]

#[path = "common/outgoing.rs"]
mod outgoing;

use telegram_draft_blocks::outgoing::{Attribute, Kind, Part::*, compose};

#[test]
fn matches_swift() {
    for (i, line) in include_str!("outgoing.txt").lines().enumerate() {
        let (bytes, records, expected) = outgoing::load(line);
        assert_eq!(outgoing::describe(outgoing::assemble(&bytes, &records)), expected, "case {}", i + 1);
    }
}

#[test]
fn refuses_invalid_text_or_incomplete_blocks() {
    let run = |end| Run { end, flags: 1, emoji: false, link: false };
    let quote = Quote { collapsed: true };
    assert!(compose(&[0xff], &[Code { end: 1 }]).is_none());
    assert!(compose("é".as_bytes(), &[Paragraph, run(1), run(2)]).is_none());
    assert!(compose(b"x", &[Paragraph, run(u32::MAX)]).is_none());
    assert!(compose(b"x", &[Paragraph, run(1), run(0)]).is_none());
    assert!(compose(b"x", &[Paragraph, run(0)]).is_none());
    assert!(compose(b"x", &[run(1)]).is_none());
    assert!(compose(b"x", &[Code { end: 0 }, run(1)]).is_none());
    assert!(compose(b"x", &[Paragraph, quote, run(1), EndQuote]).is_none());
    assert!(compose(b"x", &[quote, Paragraph, run(1), EndQuote, run(1)]).is_none());
    assert!(compose(b"x", &[quote, Paragraph, run(1)]).is_none());
    assert!(compose(b"x", &[Paragraph, run(1), EndQuote]).is_none());
    assert!(compose(b"", &[Paragraph, Run { end: 0, flags: 64, emoji: false, link: false }]).is_none());
}

#[test]
fn deep_quotes_close_inside_out_without_recursion() {
    let n = 50_000;
    let mut parts = vec![Quote { collapsed: false }; n];
    parts.extend([Quote { collapsed: true }, Paragraph, Paragraph]);
    parts.extend(std::iter::repeat_n(EndQuote, n + 1));
    let message = compose(b"", &parts).unwrap();
    assert_eq!(message.text, "\n");
    assert_eq!(message.attributes.len(), n + 1);
    assert_eq!(message.attributes[0], Attribute { range: 0..1, kind: Kind::Quote(true) });
    assert!(message.attributes[1..].iter().all(|a| a.range == (0..1) && a.kind == Kind::Quote(false)));
}

#[test]
fn code_and_following_styles_use_utf16_offsets() {
    let mut text = "aéह🪁".repeat(10_000);
    let code = Code { end: text.len() as u32 };
    let start = text.encode_utf16().count() as u32;
    text.push('x');
    let run = Run { end: text.len() as u32, flags: 63, emoji: true, link: true };
    let message = compose(text.as_bytes(), &[code, Paragraph, run]).unwrap();
    assert_eq!(message.text, format!("{}\nx", &text[..text.len() - 1]));
    assert_eq!(message.attributes.len(), 9);
    assert_eq!(message.attributes[0], Attribute { range: 0..start, kind: Kind::Pre(0) });
    assert!(message.attributes[1..].iter().all(|a| a.range == (start + 1..start + 2)));
}
