use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_encodings::{Charset, CodePage};

fn charset(name: &[u8]) -> Option<Charset> {
    Some(match name {
        b"ISO-8859-1" | b"ISO8859-1" | b"LATIN1" => Charset::Iso8859_1,
        b"ISO-8859-2" | b"ISO8859-2" | b"LATIN2" => Charset::Iso8859_2,
        b"ISO-8859-5" | b"ISO8859-5" => Charset::Iso8859_5,
        b"ISO-8859-7" | b"ISO8859-7" => Charset::Iso8859_7,
        b"ISO-8859-9" | b"ISO8859-9" | b"LATIN5" => Charset::Iso8859_9,
        b"ISO-8859-15" | b"ISO8859-15" | b"LATIN9" => Charset::Iso8859_15,
        b"WINDOWS-1250" | b"CP1250" => Charset::Windows1250,
        b"WINDOWS-1251" | b"CP1251" => Charset::Windows1251,
        b"WINDOWS-1252" | b"CP1252" => Charset::Windows1252,
        b"WINDOWS-1253" | b"CP1253" => Charset::Windows1253,
        b"WINDOWS-1254" | b"CP1254" => Charset::Windows1254,
        b"KOI8-R" => Charset::Koi8R,
        b"KOI8-U" => Charset::Koi8U,
        b"MACROMAN" | b"MACINTOSH" => Charset::MacRoman,
        b"SHIFT_JIS" | b"SHIFT-JIS" | b"SJIS" => Charset::ShiftJis,
        b"EUC-JP" => Charset::EucJp,
        b"GB18030" | b"GBK" | b"GB2312" => Charset::Gb18030,
        b"BIG5" => Charset::Big5,
        b"EUC-KR" => Charset::EucKr,
        _ => return None,
    })
}

pub fn page(number: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        let page = CodePage::new(number as i64);
        if let Some(units) = page.single_byte_units() {
            return Some(units[0x80..].iter().flat_map(|u| u.to_le_bytes()).collect());
        }
        Some(
            (0x80u8..=0xff)
                .map(|byte| u8::from(page.opens_pair(byte)))
                .collect(),
        )
    })
}

pub fn decode_page(number: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut text = Vec::new();
        CodePage::new(number as i64).decode(input, &mut text);
        Some(text)
    })
}

pub fn charset_page(charset: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || output.len() != 8 {
        return false;
    }
    let Some(number) = CodePage::for_charset(charset as i64) else {
        return false;
    };
    output.copy_from_slice(&number.to_le_bytes());
    true
}

pub fn decode_charset(name_length: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let length = usize::try_from(name_length).ok()?;
        let (name, payload) = input.split_at_checked(length)?;
        charset(name)?.decode(payload).map(String::into_bytes)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn single_byte_tables_reach_swift_in_little_endian_order() {
        for number in [1251, 1252, 1253, 866, 10000, 9999] {
            let input: Vec<_> = (128..=255).collect();
            let utf8 = answer_bytes(decode_page(number, &input)).unwrap();
            let expected: Vec<_> = std::str::from_utf8(&utf8)
                .unwrap()
                .encode_utf16()
                .flat_map(u16::to_le_bytes)
                .collect();
            assert_eq!(
                answer_bytes(page(number, &[])).unwrap(),
                expected,
                "{number}"
            );
        }
    }

    #[test]
    fn code_page_table_and_decoding_work() {
        let narrow = answer_bytes(page(1251, &[])).unwrap();
        assert_eq!(narrow.len(), 256);
        let wide = answer_bytes(page(932, &[])).unwrap();
        assert_eq!(wide.len(), 128);
        assert_eq!(wide[0x93 - 0x80], 1);
        assert_eq!(wide[0xb1 - 0x80], 0);
        assert!(answer_bytes(page(1252, &[1])).is_none());
        let decoded = answer_bytes(decode_page(932, &[0x93, 0xfa, 0x96, 0x7b, 0xb1])).unwrap();
        assert_eq!(decoded, "日本ｱ".as_bytes());
    }

    #[test]
    fn charset_page_and_decoding_refuse_bad_inputs() {
        let mut out = [0u8; 8];
        assert!(charset_page(204, &[], &mut out));
        assert_eq!(i64::from_le_bytes(out), 1251);
        assert!(!charset_page(999, &[], &mut out));
        assert!(!charset_page(204, &[0], &mut out));
        assert!(!charset_page(204, &[], &mut [0; 4]));

        let input = [b"WINDOWS-1251".as_slice(), b"\xcf\xf0\xe8"].concat();
        assert_eq!(
            answer_bytes(decode_charset(12, &input)).unwrap(),
            "При".as_bytes()
        );
        assert!(answer_bytes(decode_charset(100, &input)).is_none());
        assert!(answer_bytes(decode_charset(u64::MAX, &input)).is_none());
        let unknown = [b"UNKNOWN".as_slice(), b"abc"].concat();
        assert!(answer_bytes(decode_charset(7, &unknown)).is_none());
    }
}
