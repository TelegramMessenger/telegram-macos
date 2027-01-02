#[path = "../../document-text/tests/common/mod.rs"]
mod common;

use common::{Case, Random, compare};
use telegram_encodings::{CodePage, Order, utf8, utf16};

const PIECES: &[&str] = &[
    "a",
    "Zz 09",
    "é",
    "ж",
    "€",
    "漢字",
    "😀",
    "\u{301}",
    "\u{feff}",
    "\u{fffd}",
    "\0",
    "\r\n",
    "\u{7f}",
    "\u{80}",
    "\u{7ff}",
    "\u{800}",
    "\u{d7ff}",
    "\u{e000}",
    "\u{ffff}",
    "\u{10000}",
    "\u{10ffff}",
    "0123456789abcdef0123456789abcdef",
];
const BROKEN: &[&[u8]] = &[
    b"\x80",
    b"\xbf",
    b"\xc0\x80",
    b"\xc1\xbf",
    b"\xc3",
    b"\xe0\x9f\xbf",
    b"\xe0\xa0",
    b"\xe2\x82",
    b"\xed\xa0\x80",
    b"\xed\xbf\xbf",
    b"\xf0\x8f\xbf\xbf",
    b"\xf0\x9f\x98",
    b"\xf4\x90\x80\x80",
    b"\xf5\x80\x80\x80",
    b"\xf8\x88\x80\x80\x80",
    b"\xfe",
    b"\xff",
];
const SURROGATES: &[&u16] = &[&0xd800, &0xdbff, &0xdc00, &0xdfff];
const NARROW: [i64; 21] = [
    1250, 1251, 1252, 1253, 1254, 1255, 1256, 1257, 1258, 874, 437, 850, 852, 866, 10000, 10007, 0, 1, -1, 1361, 20932,
];
const WIDE: [i64; 4] = [932, 936, 949, 950];

fn text(random: &mut Random) -> String {
    let count = random.below(12);
    (0..count).map(|_| random.pick(PIECES)).collect()
}

fn units(text: &str, order: Order) -> Vec<u8> {
    let bytes = match order {
        Order::Little => u16::to_le_bytes,
        Order::Big => u16::to_be_bytes,
    };
    text.encode_utf16().flat_map(bytes).collect()
}

fn opens_pair(page: i64, byte: u8) -> bool {
    (0x81..=0xfe).contains(&byte) && !(page == 932 && (0xa0..=0xdf).contains(&byte))
}

fn cases() -> Vec<Case> {
    let mut random = Random::new(4495);
    let mut cases: Vec<Case> = Vec::new();
    let sample = "aé漢😀\0ж\r\n€z";
    for end in 0..=sample.len() {
        cases.push(("utf8".into(), sample.as_bytes()[..end].to_vec()));
    }
    for (mode, order) in [("utf16le", Order::Little), ("utf16be", Order::Big)] {
        let sample = units(&format!("\u{feff}{sample}"), order);
        for end in 0..=sample.len() {
            cases.push((mode.into(), sample[..end].to_vec()));
        }
    }
    for _ in 0..1500 {
        let mut input = text(&mut random).into_bytes();
        if random.below(2) == 0 {
            input.extend(random.pick(BROKEN));
            input.extend(text(&mut random).bytes());
        }
        input.splice(0..0, *b".");
        cases.push(("utf8".into(), input));
    }
    for index in 0..1000 {
        let (mode, order) = [("utf16le", Order::Little), ("utf16be", Order::Big)][index % 2];
        let mut input = units(&text(&mut random), order);
        if random.below(3) == 0 {
            let unit = random.pick(SURROGATES);
            input.extend(match order {
                Order::Little => unit.to_le_bytes(),
                Order::Big => unit.to_be_bytes(),
            });
            input.extend(units(&text(&mut random), order));
        }
        if random.below(3) == 0 {
            input.pop();
        }
        cases.push((mode.into(), input));
    }
    for page in NARROW {
        cases.push((format!("page:{page}"), (0..=255).collect()));
    }
    for page in WIDE {
        for byte in 0x81..=254 {
            cases.push((format!("page:{page}"), vec![byte]));
        }
        for lead in (0x80..=255).filter(|&byte| opens_pair(page, byte)) {
            let pairs = (0..=255).flat_map(|trail| [lead, trail]).collect();
            cases.push((format!("page:{page}"), pairs));
        }
    }
    for _ in 0..1000 {
        let page = [932, 936, 949, 950, 65001][random.below(5)];
        let mut input = Vec::new();
        for _ in 0..random.below(8) {
            input.push(0x81 + random.below(126) as u8);
            if opens_pair(page, input[input.len() - 1]) {
                input.push(random.below(256) as u8);
            }
        }
        if input.last().is_some_and(|&last| last >= 0x80) && random.below(4) == 0 {
            input.push(0x81 + random.below(8) as u8);
        }
        cases.push((format!("page:{page}"), input));
    }
    cases
}

fn answer(mode: &str, input: &[u8]) -> Vec<u8> {
    let found = |text: Option<&[u8]>| text.map_or(b"-".to_vec(), |text| [b"T", text].concat());
    match mode {
        "utf8" => found(utf8(input)),
        "utf16le" => found(utf16(input, Order::Little).as_deref()),
        "utf16be" => found(utf16(input, Order::Big).as_deref()),
        _ => {
            let page = CodePage::new(mode.trim_start_matches("page:").parse().unwrap());
            let mut answer = Vec::new();
            page.decode(input, &mut answer);
            answer.push(page.is_wide().into());
            answer.extend(input.iter().map(|&byte| u8::from(page.opens_pair(byte))));
            answer
        }
    }
}

#[test]
fn text_matches_swift() {
    compare("encoding", &cases(), answer);
}

#[test]
fn single_byte_units_match_the_utf8_decoder() {
    let bytes: Vec<_> = (0..=255).collect();
    for number in NARROW {
        let page = CodePage::new(number);
        let mut utf8 = Vec::new();
        page.decode(&bytes, &mut utf8);
        let expected: Vec<_> = str::from_utf8(&utf8).unwrap().encode_utf16().collect();
        assert_eq!(page.single_byte_units().unwrap().as_slice(), expected, "{number}");
    }
    for number in WIDE.into_iter().chain([65001]) {
        assert!(CodePage::new(number).single_byte_units().is_none(), "{number}");
    }
}

#[test]
fn first_mark_of_utf8_follows_the_system() {
    let marked = "\u{feff}\u{feff}a".as_bytes();
    let expected = if cfg!(target_vendor = "apple") { marked } else { &marked[3..] };
    assert_eq!(utf8(marked), Some(expected));
}

#[test]
fn single_bytes_outside_the_pairs_follow_the_system() {
    let expected = |page| match page {
        932 if cfg!(windows) => ["\u{80}", "\u{fffd}"],
        932 => ["\u{fffd}", "\u{fffd}"],
        936 if cfg!(windows) => ["€", "\u{fffd}"],
        936 => ["€", "\u{f8f5}"],
        _ if cfg!(windows) => ["\u{80}", "\u{fffd}"],
        949 => ["\u{80}", "\u{f8f7}"],
        _ => ["\u{80}", "\u{f8f8}"],
    };
    for page in WIDE {
        let found = [0x80, 0xff].map(|byte| {
            let mut text = Vec::new();
            CodePage::new(page).decode(&[byte], &mut text);
            String::from_utf8(text).unwrap()
        });
        assert_eq!(found, expected(page), "{page}");
    }
}

#[test]
fn controls_stay_beside_a_letter() {
    let cases: [(i64, &[u8], &str); 7] = [
        (932, b"\x1a\x1c\x7f", "\x1a\x1c\x7f"),
        (932, b"\x1a\x1c\x7f\xb1", "\x1a\x1c\x7fｱ"),
        (932, b"\x8a\xbf\x1a\x1c\x7f", "漢\x1a\x1c\x7f"),
        (932, b"\xb1\x1a\x1c\x7f\x85\x91", "ｱ\x1a\x1c\x7f\u{fffd}"),
        (936, b"\x1a\x1c\x7f\xba\xba", "\x1a\x1c\x7f汉"),
        (949, b"\x1a\x1c\x7f\xc7\xd1", "\x1a\x1c\x7f한"),
        (950, b"\x1a\x1c\x7f\xba\x7e", "\x1a\x1c\x7f漢"),
    ];
    for (page, input, expected) in cases {
        let mut text = b"\x1a".to_vec();
        CodePage::new(page).decode(input, &mut text);
        assert_eq!(String::from_utf8(text).unwrap(), format!("\x1a{expected}"), "{page} {input:?}");
    }
}

#[test]
fn long_utf8_is_checked_across_every_block() {
    for (piece, count) in [("😀", 60), ("漢", 80), ("é", 120), ("a", 240)] {
        let text = piece.repeat(count).into_bytes();
        for place in 0..text.len() {
            let mut damaged = text.clone();
            damaged[place] ^= 0x80;
            assert_eq!(utf8(&damaged).is_some(), str::from_utf8(&damaged).is_ok(), "{piece} {place}");
            assert_eq!(utf8(&text[..place]).is_some(), str::from_utf8(&text[..place]).is_ok());
        }
    }
}

#[test]
fn decoding_adds_to_the_text_that_is_there() {
    let mut text = b"a".to_vec();
    CodePage::new(1251).decode(b"\xe6", &mut text);
    CodePage::new(936).decode(b"\xc4\xe3\xba", &mut text);
    assert_eq!(text, "aж你\u{fffd}".as_bytes());
}

#[test]
fn pc_font_overrides_the_ansi_page() {
    let mut text = Vec::new();
    let page = CodePage::for_charset(254).unwrap_or(1252);
    CodePage::new(page).decode(b"Caf\x82 \xe3", &mut text);
    assert_eq!(String::from_utf8(text).unwrap(), "Café π");
}

#[test]
fn charsets_name_their_page() {
    let pages: Vec<i64> = (-1..=256).filter_map(CodePage::for_charset).collect();
    let first = [1252, 10000, 932, 949, 936, 950, 1253, 1254, 1258];
    let last = [1255, 1256, 1256, 1256, 1255, 1257, 1251, 874, 1250, 437];
    assert_eq!(pages, [&first[..], &last[..]].concat());
}
