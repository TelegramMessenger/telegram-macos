use telegram_passcode_strength::{bits, level};

#[test]
fn the_recorded_answers_of_swift() {
    for line in include_str!("swift.txt").lines() {
        let mut words = line.split(' ');
        let (hex, expected_level, expected_bits) =
            (words.next().unwrap(), words.next().unwrap(), words.next().unwrap());
        let bytes = (0..hex.len() / 2).map(|at| u8::from_str_radix(&hex[2 * at..2 * at + 2], 16).unwrap()).collect();
        let text = String::from_utf8(bytes).unwrap();
        assert_eq!(level(&text), expected_level.parse::<u8>().unwrap(), "{text:?}");
        assert_eq!(bits(&text).to_bits(), u64::from_str_radix(expected_bits, 16).unwrap(), "{text:?}");
    }
}

#[test]
fn private_letters_of_apple() {
    let expected = if cfg!(target_vendor = "apple") { 33f64.log2() } else { 6.0 };
    for letter in ["\u{f882}", "\u{f89a}", "\u{f8d6}"] {
        assert_eq!(bits(letter), expected, "{letter:?}");
    }
    assert_eq!(bits("\u{f881}"), 6.0);
}
