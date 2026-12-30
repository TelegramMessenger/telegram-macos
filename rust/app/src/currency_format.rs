use loom_bridge::border;
use telegram_currency_format::{currency, language_code_hash, language_prefix_hash, plural_form};

border! {
    fill telegram_language_code_hash = language;
    fill telegram_plural_form = plural;
    fill telegram_currency_digits = digits;
    fill telegram_currency_price = price;
    fill telegram_currency_short_price = short_price;
}

fn language(options: u64, input: &[u8], output: &mut [u8]) -> bool {
    let region = (options as u16).to_be_bytes();
    let (Ok(code), Ok(region), 4) = (
        std::str::from_utf8(input),
        std::str::from_utf8(&region),
        output.len(),
    ) else {
        return false;
    };
    let hash = match options >> 16 {
        0 => language_code_hash(code, region),
        1 => language_prefix_hash(code, region),
        _ => return false,
    };
    output.copy_from_slice(&hash.to_le_bytes());
    true
}

fn plural(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let ([], [form]) = (input, output) else {
        return false;
    };
    *form = plural_form((id >> 32) as u32, id as i32) as u8;
    true
}

fn digits(_: u64, code: &[u8], output: &mut [u8]) -> bool {
    let (Ok(code), [digits]) = (std::str::from_utf8(code), output) else {
        return false;
    };
    *digits = currency(code).decimal_digits();
    true
}

fn price(amount: u64, code: &[u8], output: &mut [u8]) -> bool {
    write(amount, code, output, false)
}

fn short_price(amount: u64, code: &[u8], output: &mut [u8]) -> bool {
    write(amount, code, output, true)
}

fn write(amount: u64, code: &[u8], output: &mut [u8], trim_zeros: bool) -> bool {
    let Ok(code) = std::str::from_utf8(code) else {
        return false;
    };
    let text = currency(code).format(amount.cast_signed(), trim_zeros);
    let Some(start) = output
        .len()
        .checked_sub(text.len())
        .filter(|start| *start != 0)
    else {
        return false;
    };
    let Ok(first) = u8::try_from(start) else {
        return false;
    };
    output[0] = first;
    output[start..].copy_from_slice(text.as_bytes());
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(amount: i64, code: &str, trim_zeros: bool) -> String {
        let mut output = vec![0; code.len() + 65];
        assert!(write(
            amount.cast_unsigned(),
            code.as_bytes(),
            &mut output,
            trim_zeros
        ));
        String::from_utf8(output[usize::from(output[0])..].to_vec()).unwrap()
    }

    #[test]
    fn language_and_signed_counts() {
        let mut hash = [0; 4];
        let mut form = [0];
        for (code, options, count, expected) in [
            ("pt_AO", 0x414f, 0_i32, 5),
            ("pt-BR", 0x4252, 0, 1),
            ("ru-RU", 0, 2, 3),
            ("ru", 0x10000, -10, 4),
            ("ru", 0, i32::MIN, 5),
            ("ar", 0, 0, 0),
            ("cy", 0, 2, 2),
        ] {
            assert!(language(options, code.as_bytes(), &mut hash));
            let id = (u64::from(u32::from_le_bytes(hash)) << 32) | u64::from(count.cast_unsigned());
            assert!(plural(id, &[], &mut form));
            assert_eq!(form, [expected]);
        }
        assert!(!language(0, &[0xff], &mut hash));
        assert!(!language(0, b"ru", &mut form));
        assert!(!plural(0, &[], &mut hash));
        assert!(!plural(0, b"ru", &mut form));
    }

    #[test]
    fn every_price_fits_the_room_that_swift_gives() {
        for code in [
            "USD",
            "TON",
            "XTR",
            "AED",
            "SDG",
            "EUR",
            "",
            "ZzZ",
            "руб",
            &"\u{fb06}".repeat(400),
        ] {
            for amount in [0, 1, -1, 1999, i64::MIN, i64::MAX] {
                for trim_zeros in [false, true] {
                    assert_eq!(
                        text(amount, code, trim_zeros),
                        currency(code).format(amount, trim_zeros)
                    );
                }
            }
        }
    }

    #[test]
    fn wrong_sizes_and_broken_text_are_refused() {
        let mut one = [0];
        assert!(digits(0, b"TON", &mut one));
        assert_eq!(one, [9]);
        assert!(!digits(0, b"TON", &mut []));
        assert!(!digits(0, b"TON", &mut [0; 2]));
        assert!(!digits(0, &[0xff], &mut one));
        assert!(!price(1999, &[0xff], &mut [0; 65]));
        assert!(!price(1999, b"USD", &mut []));
        assert!(!price(1999, b"USD", &mut [0; 6]));
        assert!(!price(1999, b"USD", &mut [0; 300]));
        let mut exact = [0; 7];
        assert!(price(1999, b"USD", &mut exact));
        assert_eq!(&exact, b"\x01$19.99");
        let mut short = [0; 5];
        assert!(short_price(1200, b"USD", &mut short));
        assert_eq!(&short[2..], b"$12");
    }
}
