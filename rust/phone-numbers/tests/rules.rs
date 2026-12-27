#![forbid(unsafe_code)]

use std::time::{Duration, Instant};
use telegram_phone_numbers::PhoneNumber;

const PIECES: [&str; 40] = [
    "0",
    "1",
    "2",
    "44",
    "77",
    "\u{661}",
    "\u{6F2}",
    "\u{FF13}",
    "+",
    "\u{FF0B}",
    "-",
    "x",
    "X",
    " ",
    "\u{A0}",
    "\t",
    "\n",
    "(",
    ")",
    "/",
    "\\",
    ",",
    ".",
    ":",
    ";",
    "#",
    "~",
    "tel:",
    ";phone-context=",
    ";isub=",
    ";ext=",
    "ext",
    "extensio\u{301}n",
    "anexo",
    "\u{301}",
    "\u{200D}",
    "\u{1F4DE}",
    "\u{10FFFF}",
    "\u{37E}",
    "a",
];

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
    let mut random = Random(3);
    let mut numbers = 0;
    for _ in 0..200_000 {
        let common = 1 + random.below(PIECES.len());
        let text: String = (0..random.below(40)).map(|_| PIECES[random.below(common)]).collect();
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
