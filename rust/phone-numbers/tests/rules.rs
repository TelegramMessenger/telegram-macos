#![forbid(unsafe_code)]

use std::collections::BTreeSet;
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
    assert_eq!(
        PhoneNumber::new(&format!("{number}{:238}", "")).map(|n| n.international()).as_deref(),
        Some("+1 415-555-2671")
    );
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

fn check(cases: &[(&str, &str, Option<&str>)]) {
    for &(text, international, region) in cases {
        let number = PhoneNumber::new(text).unwrap_or_else(|| panic!("{text:?}"));
        assert_eq!(number.international(), international, "{text:?}");
        assert_eq!(number.region_code(), region, "{text:?}");
    }
}

#[test]
fn every_sample_keeps_its_format_and_region() {
    let mut codes = BTreeSet::new();
    for line in include_str!("samples.txt").lines() {
        let fields: Vec<_> = line.splitn(3, ' ').collect();
        let code: u16 = fields[0].parse().unwrap();
        codes.insert(code);
        for sample in fields[2].split(", ") {
            let digits: String = sample.chars().filter(|c| c.is_numeric()).collect();
            let number = PhoneNumber::new(&format!("{code}{digits}")).unwrap_or_else(|| panic!("{sample}"));
            assert_eq!(number.international(), format!("+{code} {sample}"), "{sample}");
            assert_eq!(number.calling_code(), code, "{sample}");
            assert_eq!(number.region_code().unwrap_or("-"), fields[1], "{sample}");
        }
    }
    let known: BTreeSet<u16> = (1..=999)
        .filter(|&code| PhoneNumber::new(&format!("{code}23456789")).is_some_and(|n| n.calling_code() == code))
        .collect();
    assert_eq!(codes, known);
}

#[test]
fn punctuation_is_ignored() {
    check(&[
        ("+79991234567", "+7 999 123-45-67", Some("RU")),
        ("1 (415) 555-2671", "+1 415-555-2671", Some("US")),
        ("+1.415.555.2671", "+1 415-555-2671", Some("US")),
        ("44 20/7946/0958", "+44 20 7946 0958", Some("GB")),
        ("7\u{A0}999\u{A0}123\u{A0}45\u{A0}67", "+7 999 123-45-67", Some("RU")),
        ("49 [30] 1234567", "+49 30 1234567", Some("DE")),
        ("7\u{2011}999\u{2013}123\u{2212}45\u{FF0D}67", "+7 999 123-45-67", Some("RU")),
        ("7\u{2060}999\u{AD}1234\u{200B}567", "+7 999 123-45-67", Some("RU")),
        ("86\u{FF08}138\u{FF09}12345678", "+86 138 1234 5678", Some("CN")),
        ("81~3~1234~5678", "+81 31234 ext. 5678", Some("JP")),
        ("++14155552671", "+1 415-555-2671", Some("US")),
        ("\u{FF0B}14155552671", "+1 415-555-2671", Some("US")),
        ("79991234567 ...", "+7 999 123-45-67", Some("RU")),
        ("79991234567\n", "+7 999 123-45-67", Some("RU")),
        ("79991234567 \u{1F4DE}", "+7 999 123-45-67", Some("RU")),
    ]);
}

#[test]
fn other_digits_and_letters_are_read() {
    check(&[
        (
            "\u{FF17}\u{FF19}\u{FF19}\u{FF19}\u{FF11}\u{FF12}\u{FF13}\u{FF14}\u{FF15}\u{FF16}\u{FF17}",
            "+7 999 123-45-67",
            Some("RU"),
        ),
        (
            "\u{669}\u{667}\u{661}\u{665}\u{660}\u{661}\u{662}\u{663}\u{664}\u{665}\u{666}\u{667}",
            "+971 50 123 4567",
            Some("AE"),
        ),
        (
            "\u{6F9}\u{6F8}\u{6F9}\u{6F1}\u{6F2}\u{6F3}\u{6F4}\u{6F5}\u{6F6}\u{6F7}\u{6F8}\u{6F9}",
            "+98 912 345 6789",
            Some("IR"),
        ),
        ("1 800 FLOWERS", "+1 800-356-9377", Some("US")),
        ("1800flowers", "+1 800-356-9377", Some("US")),
        ("1415ab5552671", "+1 415-555-2671", Some("US")),
        ("1415abc5552671", "+1 4152225552671", None),
    ]);
}

#[test]
fn extensions_use_the_label_of_the_calling_code() {
    check(&[
        ("14155552671 ext. 55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671x55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671X55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671,,55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 , 55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671#55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671;ext=55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 extensi\u{F3}n 55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 extensio\u{301}n 55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 \u{FF45}\u{FF58}\u{FF54}\u{FF4E} 55", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 int: 55#", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 - 55#", "+1 415-555-2671 ext. 55", Some("US")),
        ("14155552671 x\u{665}\u{665}", "+1 415-555-2671 ext. \u{665}\u{665}", Some("US")),
        ("14155552671 x1/x2", "+1 415-555-2671", Some("US")),
        ("442079460958 x55", "+44 20 7946 0958 x55", Some("GB")),
        ("40213456789 x55", "+40 21 345 6789 int 55", Some("RO")),
        ("5111234567 x55", "+51 1 1234567 Anexo 55", Some("PE")),
        ("59821234567 x55", "+598 2123 4567 int. 55", Some("UY")),
        ("886221234567 x55", "+886 2 2123 4567#55", Some("TW")),
    ]);
}

#[test]
fn telephone_addresses() {
    check(&[
        ("tel:4155552671;phone-context=+1", "+1 415-555-2671", Some("US")),
        ("tel:+14155552671;phone-context=example.com", "+1 415-555-2671", Some("US")),
        ("14155552671;isub=12345", "+1 415-555-2671", Some("US")),
        ("14155552671;phone-context=+1", "+1 55552671", None),
        ("tel:4155552671;phone-context=+1;x=y", "+1 415-555-2671", Some("US")),
    ]);
}

#[test]
fn national_prefixes_are_dropped() {
    check(&[
        ("44 (0) 20 7946 0958", "+44 20 7946 0958", Some("GB")),
        ("7 8 999 123 45 67", "+7 999 123-45-67", Some("RU")),
        ("49 0 30 1234567", "+49 30 1234567", Some("DE")),
        ("1 1 415 555 2671", "+1 415-555-2671", Some("US")),
        ("52 044 55 1234 5678", "+52 1 55 1234 5678", Some("MX")),
        ("54 0 11 15 2345 6789", "+54 9 11 2345-6789", Some("AR")),
        ("55 0 15 11 2345 6789", "+55 11 2345-6789", Some("BR")),
        ("55 0 11 2345 6789", "+55 11 2345-6789", Some("BR")),
        ("378 886377", "+378 (0549) 886377", Some("SM")),
        ("378 0549 886377", "+378 (0549) 886377", Some("SM")),
        ("36 06 1 234 5678", "+36 1 234 5678", Some("HU")),
        ("86 17951 138 1234 5678", "+86 138 1234 5678", Some("CN")),
    ]);
}

#[test]
fn leading_zeros_become_one() {
    check(&[
        ("390612345678", "+39 06 1234 5678", Some("IT")),
        ("39000612345678", "+39 06 1234 5678", Some("IT")),
        ("3900", "+39 00", None),
        ("39000", "+39 00", None),
        ("88800326587", "+888 0326587", Some("001")),
        ("888000123", "+888 0123", Some("001")),
        ("8880001234567", "+888 01234567", Some("001")),
        ("2250123456", "+225 0123456", Some("CI")),
    ]);
}

#[test]
fn short_long_and_unassigned_numbers() {
    check(&[
        ("7999", "+7 999", None),
        ("4420", "+44 20", None),
        ("44207946", "+44 207946", None),
        ("4420794609581", "+44 20794609581", None),
        ("441234567890123456", "+44 1234567890123456", None),
        ("19991234567", "+1 999-123-4567", None),
        ("77012345678", "+7 701 234 5678", Some("KZ")),
        ("447624456789", "+44 7624 456789", Some("IM")),
        ("6189162123", "+61 89162123", None),
        ("2126528812345", "+212 6528812345", None),
        ("2622691234", "+262 2691234", Some("YT")),
        ("247123", "+247 123", Some("AC")),
        ("80012345678", "+800 1234 5678", Some("001")),
        ("8701234567", "+870 1234567", Some("001")),
        ("97912345678", "+979 12345678", Some("001")),
        ("882123456789", "+882 123456789", Some("001")),
    ]);
}

#[test]
fn rejected_text() {
    let rejected = [
        "",
        "+",
        "1",
        "12",
        "71",
        "441",
        "abc",
        "ext 5",
        "0",
        "0123456789",
        "999123456",
        "2101234567",
        "4412345678901234567",
        "7999123456\u{301}7",
        "7999\u{1F4DE}1234567",
        "7999:1234567",
        "7999+1234567",
        "7999\n1234567",
        "14155552671;ext=12345678",
        "14155552671 y: 5",
        "7999\u{1F4DE}/x",
        "tel:4155552671;phone-context=1",
        "14155552671 x12345678",
        "442",
        "3911234567890123456",
    ];
    for text in rejected {
        assert!(PhoneNumber::new(text).is_none(), "{text:?}");
    }
}

#[test]
fn numbering_plans_newer_than_the_metadata_are_grouped() {
    for (typed, shown, region) in [
        ("225 0123456789", "+225 01 23 45 6789", "CI"),
        ("225 2123456789", "+225 21 23 4 56789", "CI"),
        ("229 0195123456", "+229 01 95 12 34 56", "BJ"),
        ("57 6012345678", "+57 601 2345678", "CO"),
        ("383 43201234", "+383 43 201 234", "XK"),
        ("383 390123456", "+383 390 123 456", "XK"),
        ("383 80012345", "+383 800 12345", "XK"),
        ("383 043201234", "+383 43 201 234", "XK"),
        ("225 01234567", "+225 01 23 45 67", "CI"),
        ("57 3211234567", "+57 321 1234567", "CO"),
    ] {
        let number = PhoneNumber::new(typed).unwrap();
        assert_eq!(number.international(), shown, "{typed}");
        assert_eq!(number.region_code(), Some(region), "{typed}");
    }
}
