use telegram_passcode_strength::level;

#[test]
fn empty_passcode_has_no_strength() {
    assert_eq!(level(""), 0);
}

#[test]
fn repeated_and_sequential_characters_are_weak() {
    for passcode in ["111111", "aaaaaa", "abcdef", "123456"] {
        assert_eq!(level(passcode), 1, "{passcode}");
    }
}

#[test]
fn common_words_and_substitutions_stay_weak() {
    for passcode in ["password", "p@ssw0rd", "пароль", "iloveyou2024"] {
        assert_eq!(level(passcode), 1, "{passcode}");
    }
}

#[test]
fn keyboard_and_cyrillic_sequences_are_weak() {
    for passcode in ["qwerty", "zxcvbn", "йцукен"] {
        assert_eq!(level(passcode), 1, "{passcode}");
    }
}

#[test]
fn dates_and_mixed_simple_patterns_are_weak() {
    assert_eq!(level("2024"), 1);
    assert_eq!(level("abcABC123"), 1);
    assert_eq!(level("telegram42"), 1);
}

#[test]
fn numeric_codes_of_up_to_eight_digits_are_weak() {
    for passcode in ["7", "4829", "482915", "7391642", "73916428"] {
        assert_eq!(level(passcode), 1, "{passcode}");
    }
}

#[test]
fn uncorrelated_short_passcodes_are_medium() {
    for passcode in ["Tr9$kla", "N7v%zqwx", "RedSun42!"] {
        assert_eq!(level(passcode), 2, "{passcode}");
    }
}

#[test]
fn long_or_high_entropy_passcodes_are_strong() {
    for passcode in ["Aa1!Bb2@Cc3#", "X7$kQ9#zL2^mV4&p", "correct horse battery staple"] {
        assert_eq!(level(passcode), 3, "{passcode}");
    }
}
