use telegram_passcode_strength as passcode;

pub fn level(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Ok(text), [level]) = (str::from_utf8(input), output) else { return false };
    *level = passcode::level(text);
    true
}

pub fn bits(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Ok(text), Ok(bits)) = (str::from_utf8(input), <&mut [u8; 8]>::try_from(output)) else { return false };
    *bits = passcode::bits(text).to_ne_bytes();
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_passcode_gets_its_level_and_bits_and_wrong_sizes_are_refused() {
        for text in ["", "1234", "P@ssw0rd2024!", "пароль1990привет", "xK9#mQ2$vL7!pR4&"] {
            let (mut kept_level, mut kept_bits) = ([9], [0; 8]);
            assert!(level(0, text.as_bytes(), &mut kept_level) && bits(0, text.as_bytes(), &mut kept_bits));
            assert_eq!(kept_level[0], passcode::level(text));
            assert_eq!(f64::from_ne_bytes(kept_bits), passcode::bits(text));
        }
        assert!(!level(0, b"1234", &mut []) && !level(0, &[0xff], &mut [0]));
        assert!(!bits(0, b"1234", &mut [0; 7]) && !bits(0, &[0xff], &mut [0; 8]));
    }
}
