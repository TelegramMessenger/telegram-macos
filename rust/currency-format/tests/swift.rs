mod common;

use telegram_currency_format::{Form, append_grouped_unsigned_integer, currency, language_hash, plural_form};

#[test]
fn recorded_prices_and_plural_forms() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn keeps_signed_remainders_and_the_low_four_language_bytes() {
    assert_eq!(language_hash("pt-pt"), 0x742d7074);
    assert_eq!(plural_form(language_hash("pt-pt"), 0), Form::Other);
    assert_eq!(plural_form(language_hash("pt"), 0), Form::One);
    assert_eq!(plural_form(language_hash("ru\0en"), -10), Form::Many);
    assert_eq!(plural_form(language_hash("ru"), -1), Form::Other);
    assert_eq!(plural_form(0, 1), Form::Other);
}

#[test]
fn minor_units_round_away_from_zero_and_reject_overflow() {
    let usd = currency("usd");
    assert_eq!(usd.minor_units(-1.125), Some(-113));
    assert_eq!(usd.minor_units(1.125), Some(113));
    assert_eq!(usd.minor_units(-0.0), Some(0));
    let stars = currency("XTR");
    let top = i64::MAX as f64;
    assert_eq!(stars.minor_units(-top), Some(i64::MIN));
    assert_eq!(stars.minor_units(top.next_down()), Some(i64::MAX - 1023));
    for v in [top, (-top).next_down(), f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert_eq!(stars.minor_units(v), None);
    }
    for cents in 0..=1_000_000 {
        assert_eq!(usd.minor_units(f64::from(cents) / 100.0), Some(i64::from(cents)));
    }
}

#[test]
fn grouping_appends_and_codes_keep_their_spelling() {
    let mut text = String::from("-");
    append_grouped_unsigned_integer(1234, "::", &mut text);
    append_grouped_unsigned_integer(5678, "", &mut text);
    assert_eq!(text, "-1::2345678");
    assert_eq!(currency("ZzZ").format(-123456, false), "-1,234.56 ZzZ");
    assert_eq!(currency("").format(100, true), "1");
    assert_eq!(currency("\u{212a}wd").format(1234, false), "د.ك.\u{200f} 1.234");
    assert_eq!(currency("\u{17f}ek").format(1999, false), "19,99 kr");
    assert_eq!(currency("руб").format(1999, false), "19.99 руб");
}

#[test]
fn grouping_preserves_the_prefix_and_all_twenty_digits() {
    let mut text = String::from("€ ");
    append_grouped_unsigned_integer(u64::MAX, " ", &mut text);
    assert_eq!(text, "€ 18 446 744 073 709 551 615");
    for (amount, expected) in [(0, "0"), (999, "999"), (1000, "1,000"), (1000000, "1,000,000")] {
        text.clear();
        append_grouped_unsigned_integer(amount, ",", &mut text);
        assert_eq!(text, expected);
    }
}
