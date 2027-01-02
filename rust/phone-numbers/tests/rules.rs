#![forbid(unsafe_code)]

use std::time::{Duration, Instant};
use telegram_phone_numbers::{PhoneNumber, shown};

const PIECES: &str = "0|1|2|44|77|\u{661}|\u{6F2}|\u{FF13}|+|\u{FF0B}|-|x|X| |\u{A0}|\t|\n|(|)|/|\\|,|.|:|;|#|~|tel:|\
    ;phone-context=|;isub=|;ext=|ext|extensio\u{301}n|anexo|\u{301}|\u{200D}|\u{1F4DE}|\u{10FFFF}|\u{37E}|a";

struct Random(u64);

impl Random {
    fn below(&mut self, end: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        usize::try_from(self.0 >> 33).unwrap() % end
    }
}

#[test]
fn a_number_keeps_its_calling_code_and_region() {
    let number = PhoneNumber::new("7\u{A0}(999) 123-45-67 x5").unwrap();
    assert_eq!(number.calling_code(), 7);
    assert_eq!(number.region_code(), Some("RU"));
    assert_eq!(number.international(), "+7 999 123-45-67 ext. 5");
}

#[test]
fn any_text_is_read_safely() {
    let pieces: Vec<_> = PIECES.split('|').collect();
    let mut random = Random(3);
    let mut numbers = 0;
    for _ in 0..200_000 {
        let common = 1 + random.below(pieces.len());
        let text: String = (0..random.below(40)).map(|_| pieces[random.below(common)]).collect();
        let Some(number) = PhoneNumber::new(&text) else { continue };
        numbers += 1;
        let international = number.international();
        assert!(international.starts_with(&format!("+{} ", number.calling_code())), "{text:?}");
        assert!(international.encode_utf16().count() < 64, "{text:?}");
        assert!(number.region_code().is_none_or(|region| matches!(region.len(), 2 | 3)), "{text:?}");
    }
    assert!(numbers > 1_000, "{numbers}");
}

#[test]
fn text_over_the_limit_is_refused() {
    let number = "14155552671";
    assert!(PhoneNumber::new(&format!("{number}{:238}", "")).is_some());
    assert!(PhoneNumber::new(&format!("{number}{:239}", "")).is_none());
    assert!(PhoneNumber::new(&"\u{1F4DE}".repeat(1 << 20)).is_none());
}

#[test]
fn the_slowest_text_is_read_in_time() {
    let start = Instant::now();
    for filler in [",", " ", "-", " ,", "x ", ", x", "1-", "1,", "/ ", "12345678", "extensio", "\\ "] {
        let text = format!("1234567{}{:110}", filler.repeat(120 / filler.len()), "");
        for tail in ["", "z", "#", "1", "z1", "1#"] {
            let _ = PhoneNumber::new(&format!("{text}{tail}"));
        }
    }
    assert!(start.elapsed() < Duration::from_secs(2));
}

#[test]
fn the_digits_that_were_typed_are_shown() {
    for (text, expected) in [
        ("79991234567", Some("+7 999 123-45-67")),
        ("+8880032 6587", Some("+888 0032 6587")),
        ("44 (0) 20 7946 0958", Some("+44 (0) 20 7946 0958")),
        ("79991234567\u{301}", Some("+7 9991234567\u{301}")),
        ("\u{FF17}9991234567", None),
        ("42", None),
    ] {
        assert_eq!(shown(text).as_deref(), expected, "{text:?}");
    }
}

fn read(field: &str) -> String {
    let mut parts = field.split("\\u{");
    let mut text = parts.next().unwrap().to_owned();
    for part in parts {
        let (code, rest) = part.split_once('}').unwrap();
        text.push(char::from_u32(u32::from_str_radix(code, 16).unwrap()).unwrap());
        text.push_str(rest);
    }
    text
}

fn field(field: &str) -> Option<&str> {
    Some(field).filter(|&field| field != "-")
}

#[test]
fn every_text_is_read_as_in_swift() {
    let mut numbers = 0;
    for line in include_str!("swift.txt").lines() {
        let [text, international, region, typed] = line.split('\t').collect::<Vec<_>>().try_into().unwrap();
        let number = PhoneNumber::new(&read(text));
        assert_eq!(number.as_ref().map(PhoneNumber::international), field(international).map(read), "{text}");
        assert_eq!(number.as_ref().and_then(PhoneNumber::region_code), field(region), "{text}");
        assert_eq!(shown(&read(text)), field(typed).map(read), "{text}");
        numbers += usize::from(number.is_some());
    }
    assert_eq!(numbers, 93);
}
