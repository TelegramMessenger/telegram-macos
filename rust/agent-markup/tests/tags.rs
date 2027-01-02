#![forbid(unsafe_code)]

use telegram_agent_markup::{decode, encode};

#[test]
fn nested_and_identical_ranges_survive() {
    let nested = encode("bold italic", &[0..11, 5..11]).unwrap();
    assert_eq!(nested, "<f0>bold <f1>italic</f1></f0>");
    assert_eq!(decode(&nested, 2).unwrap().1, [0..11, 5..11]);
    let same = encode("both", &[0..4, 0..4]).unwrap();
    assert_eq!(same, "<f0><f1>both</f1></f0>");
    assert_eq!(decode(&same, 2).unwrap().1, [0..4, 0..4]);
}

#[test]
fn adjacent_and_out_of_order_ranges_keep_their_numbers() {
    assert_eq!(encode("plain", &[]).unwrap(), "plain");
    assert_eq!(encode("", &[]).unwrap(), "");
    assert_eq!(
        encode("HelloWorld", &[0..5, 5..10]).unwrap(),
        "<f0>Hello</f0><f1>World</f1>"
    );
    assert_eq!(
        encode("bold italic", &[0..4, 0..11]).unwrap(),
        "<f1><f0>bold</f0> italic</f1>"
    );
    assert_eq!(
        encode("bold italic", &[5..11, 0..11]).unwrap(),
        "<f1>bold <f0>italic</f0></f1>"
    );
    let deep = encode("abcdef", &[2..4, 0..6, 1..5, 0..6]).unwrap();
    assert_eq!(deep, "<f1><f3>a<f2>b<f0>cd</f0>e</f2>f</f3></f1>");
    assert_eq!(
        decode(&deep, 4),
        Some(("abcdef".into(), vec![2..4, 0..6, 1..5, 0..6]))
    );
}

fn one(text: &str, range: std::ops::Range<usize>) -> Option<String> {
    encode(text, std::slice::from_ref(&range))
}

#[test]
fn invalid_and_overlapping_ranges_are_refused() {
    assert_eq!(one("abc", 0..4), None);
    assert_eq!(one("abc", 1..1), None);
    assert_eq!(one("", 0..0), None);
    assert_eq!(encode("abcdef", &[0..4, 2..6]), None);
    assert_eq!(encode("abcdef", &[0..6, 1..4, 3..5]), None);
}

#[test]
fn angle_brackets_and_long_or_zero_led_numbers() {
    let literal = "plain <tag> <f1000> <f> </f> <F0> <f0 > <f0";
    assert_eq!(decode(literal, 0), Some((literal.into(), vec![])));
    assert_eq!(decode("<f0>x</f0>", 0), None);
    assert_eq!(
        decode("<f00>a</f0> <f001>b</f01>", 2),
        Some(("a b".into(), vec![0..1, 2..3]))
    );
    assert_eq!(
        decode("x < <f0>a <f1000> b</f0> > y", 1),
        Some((
            "x < a <f1000> b > y".into(),
            std::iter::once(4..15).collect()
        ))
    );
    let family = "👨‍👩‍👧‍👦";
    let marked = format!("hi <f0>{family}</f0>!");
    let range = 3..3 + family.encode_utf16().count();
    assert_eq!(
        encode(&format!("hi {family}!"), std::slice::from_ref(&range)).unwrap(),
        marked
    );
    assert_eq!(
        decode(&marked, 1),
        Some((format!("hi {family}!"), vec![range]))
    );
}

#[test]
fn broken_markup_is_refused() {
    for (marked, count) in [
        ("<f0>a</f1>", 2),
        ("<f0>a</f0>", 2),
        ("<f0></f0>x", 1),
        ("<f0>a</f0><f0>b</f0>", 1),
        ("<f0>unclosed", 1),
        ("extra</f0>", 1),
        ("<f0>a<f1>b</f0>c</f1>", 2),
        ("<f1>out of range</f1>", 1),
    ] {
        assert_eq!(decode(marked, count), None, "{marked}");
    }
}
