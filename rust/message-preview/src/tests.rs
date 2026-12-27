use crate::shorten::cut;
use crate::table::bits;
use crate::walk::Walk;
use crate::{Shortened, shorten, sorted_marks};
use std::ops::Range;

const LETTERS: u64 = 0xCEE2_40CE_03B0_E8D1;
const TEXTS: u64 = 0x1E21_4373_9D00_0A98;
const SIGNS: [u32; 70] = [
    0x61, 0x7A, 0x31, 0x20, 0x0A, 0x00, 0xAD, 0xA9, 0xE9, 0x431, 0x300, 0x315, 0x31B, 0x334, 0x345, 0x34F, 0x5B7,
    0x639, 0x64E, 0x651, 0x600, 0x6DD, 0x903, 0x915, 0x93C, 0x93F, 0x94D, 0x9CD, 0xD4E, 0xE01, 0xE33, 0x102B, 0x1039,
    0x1100, 0x1161, 0x11A8, 0x11FA, 0x200B, 0x200C, 0x200D, 0x200D, 0x20E3, 0x2139, 0x2764, 0x3099, 0x4E2D, 0xAC00,
    0xAC01, 0xD7A4, 0xF860, 0xF861, 0xF862, 0xF86C, 0xF870, 0xFE0F, 0xFF9E, 0x11046, 0x113B8, 0x113BA, 0x1193F,
    0x1D165, 0x1D400, 0x1F1E6, 0x1F1FF, 0x1F3FD, 0x1F468, 0x1F469, 0x1FAE8, 0xE0062, 0xE0100,
];

struct Random(u64);

impl Random {
    fn below(&mut self, count: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as usize % count
    }
}

struct Answers(u64);

impl Answers {
    fn new() -> Self {
        Self(0xCBF2_9CE4_8422_2325)
    }

    fn add(&mut self, number: usize) {
        self.0 = (self.0 ^ number as u64).wrapping_mul(0x100_0000_01B3);
    }

    fn ask(&mut self, letters: &[u32], limit: usize, budget: usize, emoji: &[Range<usize>]) {
        let text: String = letters.iter().filter_map(|&letter| char::from_u32(letter)).collect();
        ends(&text).into_iter().for_each(|end| self.add(end));
        let result = cut(&text, limit, budget, emoji);
        self.add(result.end);
        result.removed.iter().for_each(|range| [range.start, range.end].into_iter().for_each(|unit| self.add(unit)));
        let sorted = sorted_marks(&text);
        assert_ne!(sorted.as_ref(), Some(&text));
        sorted.unwrap_or(text).bytes().for_each(|byte| self.add(byte.into()));
    }
}

fn ends(text: &str) -> Vec<usize> {
    let mut walk = Walk::new(text);
    let mut ends = Vec::new();
    while let Some(end) = walk.end() {
        while walk.at < end {
            walk.pass(walk.letter(walk.at).unwrap());
        }
        ends.push(walk.unit);
    }
    ends
}

#[test]
fn letters_have_the_answers_of_swift() {
    let mut answers = Answers::new();
    for x in 0..=0x10FFFF {
        if !matches!(x, 0..0x34000 | 0xE0000..0xE1000) {
            assert_eq!(char::from_u32(x).map_or(0, bits), 0);
            continue;
        }
        let text = [
            0x61, x, x, 0x34F, x, 0x0A, 0x1F468, x, 0x200D, 0x2764, x, 0x0A, 0x915, 0x94D, x, 0x94D, 0x915, 0x0A,
            0x600, x, 0x1F600, 0x0A, 0x200D, x, 0x200D, x, 0x0A, 0x1F1E6, x, 0x1F1E7, 0x0A, 0xF861, x, 0x61, x, 0x0A,
            0x1100, x, 0x11A8, 0x0A, 0x65, 0x301, 0x327, x, 0x31B, 0x334, 0x5B0,
        ];
        answers.ask(&text, 40, 40, &[]);
    }
    assert_eq!(answers.0, LETTERS);
}

#[test]
fn random_texts_have_the_answers_of_swift() {
    let (mut answers, mut random) = (Answers::new(), Random(1));
    for _ in 0..100_000 {
        let few: Vec<_> = (0..=random.below(7)).map(|_| SIGNS[random.below(SIGNS.len())]).collect();
        let all = random.below(4) == 0;
        let most = if random.below(10) == 0 { 80 } else { 14 };
        let from = if all { &SIGNS[..] } else { &few };
        let text: Vec<_> = (0..random.below(most)).map(|_| from[random.below(from.len())]).collect();
        let place = |random: &mut Random| {
            let start = random.below(text.len() + 1);
            start..start + random.below(5)
        };
        let emoji: Vec<_> = (0..random.below(4)).map(|_| place(&mut random)).collect();
        answers.ask(&text, random.below(20) + 1, random.below(20), &emoji);
    }
    assert_eq!(answers.0, TEXTS);
}

#[test]
fn a_character_at_the_end_stays_whole() {
    for (last, units) in [
        ("b", 1),
        ("e\u{301}", 2),
        ("👨‍👩‍👧‍👦", 11),
        ("🇫🇷", 4),
        ("👍🏽", 4),
        ("क्षि", 4),
        ("각", 1),
        ("\u{1100}\u{1161}\u{11A8}", 3),
        ("\u{F861}abc", 4),
    ] {
        let text = "a".repeat(399) + last + "bc";
        assert_eq!(shorten(&text, 1, &[]), Shortened { end: 399 + units, removed: vec![] }, "{last}");
        assert_eq!(shorten(&text, 0, &[]).end, 399 + units);
        assert_eq!(shorten(&text, 2, &[]).end, text.encode_utf16().count());
    }
}

#[test]
fn only_what_can_be_seen_counts() {
    assert_eq!(shorten(&"a \n".repeat(500), 1, &[]).end, 1198);
    assert_eq!(shorten(&"\u{200B}".repeat(5000), 1, &[]).end, 5000);
    assert_eq!(shorten("", 1, &[]), Shortened::default());
}

fn removed(text: &str, emoji: &[Range<usize>]) -> Vec<(usize, usize)> {
    shorten(text, 1, emoji).removed.iter().map(|range| (range.start, range.end)).collect()
}

#[test]
fn a_letter_keeps_four_marks() {
    let text = "ab".to_owned() + &"\u{301}".repeat(6) + "\u{FE0F}\u{302}c";
    assert_eq!(removed(&text, &[]), [(6, 8), (9, 10)]);
    assert_eq!(removed(" \u{301}a", &[]), [(1, 2)]);
    let many = ("a".to_owned() + &"\u{301}".repeat(4)).repeat(150);
    assert_eq!(shorten(&many, 1, &[]), Shortened { end: 500, removed: vec![] });
}

#[test]
fn a_mark_after_a_joiner_stays() {
    for word in [
        "র\u{200D}্যাব",
        "র\u{200D}্যালি আজ",
        "র\u{200C}্যান্ড",
        "अ\u{200D}ॅप",
        "અ\u{200D}ૅપ",
        "କ\u{200D}୍ୟୁବା",
        "ಕಾರ\u{200D}್ಯ",
        "ర\u{200D}్య",
        "ක\u{200D}්ෂ",
        "ប\u{200D}៉ី",
        "ស\u{200C}៊ី",
        "خانه\u{200C}ِ",
        "ه\u{200D}ُ",
        "ו\u{200D}ֹ",
        "a\u{200D}\u{200D}\u{200C}\u{301}",
    ] {
        assert_eq!(removed(word, &[]), [], "{word}");
    }
    assert_eq!(removed(" \u{200D}\u{301}\u{200C}\u{301}a", &[]), [(2, 3), (4, 5)]);
}

#[test]
fn each_written_letter_of_a_joined_one_keeps_four_marks() {
    for word in
        ["कॉन्फ़्रेंस", "इन्फ़्रेंट्री", "कार्त्स्न्य॑म्", "वृष्ट्रृँ॒॑", "ကင်္ဘျို့", "লক্ষ্ম্যাঁ", "ശാസ്ത്രീയ", "ශ්\u{200D}ර්\u{200D}ය", "ស្ត្រ៊ីំ", "རྒྱུད", "לַ֖יִם"]
    {
        assert_eq!(removed(word, &[]), [], "{word}");
    }
    assert_eq!(removed(&"क्".repeat(200), &[]), []);
    let heap = "क".to_owned() + &"\u{301}".repeat(9) + "्र" + &"\u{323}".repeat(9) + "\u{200D}" + &"\u{301}".repeat(9);
    assert_eq!(removed(&heap, &[]), [(5, 11), (16, 21), (22, 31)]);
}

#[test]
fn a_new_mark_stays_on_its_letter() {
    for word in ["ب\u{897}ا", "\u{11380}\u{113BB}\u{11384}", "\u{16100}\u{1611E}\u{16103}\u{1612F}"] {
        assert_eq!(removed(word, &[]), [], "{word}");
    }
    assert_eq!(removed("\u{897}ب", &[]), [(0, 1)]);
}

#[test]
fn joiners_lead_to_no_more_than_four_marks() {
    for joiner in ["\u{200C}", "\u{200D}", "\u{200D}\u{200C}"] {
        for marks in ["\u{301}", "\u{9CD}\u{301}", "\u{897}"] {
            let row = "র".to_owned() + &(joiner.to_owned() + marks).repeat(300) + "ব";
            let Shortened { end, removed } = shorten(&row, 1, &[]);
            let units: usize = removed.iter().map(Range::len).sum();
            assert_eq!(end, row.encode_utf16().count());
            assert_eq!(units, 300 * marks.chars().count() - 4, "{row:?}");
        }
    }
}

#[test]
fn a_custom_emoji_stays_whole_with_its_marks() {
    let text = "ab".to_owned() + &"\u{301}".repeat(8) + "c";
    assert_eq!(removed(&text, &[1..8, 8..10]), [(8, 10)]);
    assert_eq!(removed(&text, &[8..10, 1..8]), [(8, 10)]);
    let joined = "🤡\u{200D}\u{301}".to_owned() + &"\u{200C}\u{301}".repeat(5);
    assert_eq!(removed(&joined, &[0..2, 14..16]), [(11, 12), (13, 14)]);
    assert_eq!(removed(&joined, &[0..14, 14..16]), []);
    let long = "a".repeat(500);
    assert_eq!(shorten(&long, 1, &[390..399, 399..410]).end, 410);
    assert_eq!(shorten(&long, 1, &[399..410, 390..399]).end, 410);
    assert_eq!(shorten(&long, 1, &[390..399, 400..410]).end, 400);
}

#[test]
fn only_long_rows_of_marks_are_sorted() {
    assert_eq!(sorted_marks("plain, просто, 简单, e\u{301}\u{323}\u{301}\u{323}"), None);
    assert_eq!(sorted_marks(&("e".to_owned() + &"\u{301}".repeat(50))), None);
    let text = "x\u{301}\u{323}e\u{301}\u{323}\u{302}\u{334}\u{324}z";
    assert_eq!(sorted_marks(text).unwrap(), "x\u{301}\u{323}e\u{334}\u{323}\u{324}\u{301}\u{302}z");
}

#[test]
fn long_rows_take_no_longer_for_each_letter() {
    let count = 200_000;
    let row = |unit: &str| unit.repeat(count);
    for (text, pieces) in [
        (row("\u{600}"), count),
        (row("\u{600}\u{301}"), count),
        (row("\u{301}"), 1),
        (row("\u{200D}"), count / 2),
        (row("\u{200C}"), count),
        (row("🇫"), count / 2),
        ("\u{F860}".to_owned() + &row("🇫"), count / 2 + 1),
        (row("\u{F862}"), count - 4),
        (row("क्"), 1),
        ("👩".to_owned() + &row("\u{200D}👩"), 1),
        ("a\u{34F}\u{2139}".to_owned() + &row("\u{200C}"), 2),
        ("a".to_owned() + &row("\u{200C}\u{301}"), count + 1),
        ("a".to_owned() + &row("\u{200D}\u{301}"), count + 1),
    ] {
        assert_eq!(ends(&text).len(), pieces, "{:?}", &text[..12]);
        assert!(shorten(&text, usize::MAX, &[]).end > 0);
        sorted_marks(&text);
    }
}
