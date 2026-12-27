use loom_bridge::border;
use telegram_host_names::to_ascii;

border! {
    fill telegram_host_name_to_ascii = host_name_to_ascii;
}

pub fn host_name_to_ascii(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(name) = std::str::from_utf8(input) else {
        return false;
    };
    let Some(ascii) = to_ascii(name) else {
        return false;
    };
    let bytes = ascii.as_bytes();
    let Some(len) = u16::try_from(bytes.len()).ok() else {
        return false;
    };
    let Some(total) = bytes.len().checked_add(2) else {
        return false;
    };
    if output.len() < total {
        return false;
    }
    output[..2].copy_from_slice(&len.to_le_bytes());
    output[2..total].copy_from_slice(bytes);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn convert(name: &[u8]) -> Option<String> {
        let mut out = [0u8; 256];
        if !host_name_to_ascii(0, name, &mut out) {
            return None;
        }
        let len = usize::from(u16::from_le_bytes([out[0], out[1]]));
        Some(String::from_utf8(out[2..2 + len].to_vec()).unwrap())
    }

    #[test]
    fn valid_and_mixed_script_names_match_swift() {
        for (input, expected) in [
            ("bücher.example", "xn--bcher-kva.example"),
            ("пример.рф", "xn--e1afmkfd.xn--p1ai"),
            ("аpple.com", "xn--pple-43d.com"),
            ("gооgle.com", "xn--ggle-55da.com"),
            ("a.א.com", "a.xn--4db.com"),
            ("a-παράδειγμα.com", "xn--a--x8btblgi0b5a1bn.com"),
            ("example.org", "example.org"),
        ] {
            assert_eq!(
                convert(input.as_bytes()).as_deref(),
                Some(expected),
                "{input}"
            );
        }
    }

    #[test]
    fn invalid_names_bad_utf8_and_short_buffers_are_refused() {
        assert_eq!(convert(&[0xFF, 0xFE]), None);
        assert_eq!(convert(b""), None);
        assert_eq!(convert("אa.com".as_bytes()), None);
        assert_eq!(convert(b"xn--99999999.com"), None);
        let mut tiny = [0u8; 4];
        assert!(!host_name_to_ascii(0, b"example.org", &mut tiny));
        let mut empty = [];
        assert!(!host_name_to_ascii(0, b"a", &mut empty));
    }
}
