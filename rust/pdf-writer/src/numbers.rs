const DIGITS: &[u8; 16] = b"0123456789ABCDEF";
const TWO_DIGITS: &[u8; 200] = b"\
0001020304050607080910111213141516171819\
2021222324252627282930313233343536373839\
4041424344454647484950515253545556575859\
6061626364656667686970717273747576777879\
8081828384858687888990919293949596979899";

pub fn whole(mut value: usize, output: &mut Vec<u8>) {
    if value < 10 {
        return output.push(b'0' + value as u8);
    }
    if value < 100 {
        let pair = value * 2;
        return output.extend_from_slice(&TWO_DIGITS[pair..pair + 2]);
    }
    let mut digits = [0u8; 20];
    let mut at = digits.len();
    while value >= 100 {
        let pair = (value % 100) * 2;
        value /= 100;
        at -= 2;
        digits[at] = TWO_DIGITS[pair];
        digits[at + 1] = TWO_DIGITS[pair + 1];
    }
    if value < 10 {
        at -= 1;
        digits[at] = b'0' + value as u8;
    } else {
        let pair = value * 2;
        at -= 2;
        digits[at] = TWO_DIGITS[pair];
        digits[at + 1] = TWO_DIGITS[pair + 1];
    }
    output.extend_from_slice(&digits[at..]);
}

pub fn number(value: f64, output: &mut Vec<u8>) {
    if value == 0.0 || !value.is_finite() {
        return output.push(b'0');
    }
    let scaled = value.clamp(-1_000_000.0, 1_000_000.0) * 100.0;
    let cut = scaled as i64;
    let rest = scaled - cut as f64;
    let hundredths = cut + i64::from(rest >= 0.5) - i64::from(rest <= -0.5);
    if hundredths == 0 {
        return output.push(b'0');
    }
    let mut digits = [0u8; 16];
    let mut at = digits.len();
    let size = hundredths.unsigned_abs() as u32;
    let part = (size % 100) as usize;
    if part != 0 {
        let pair = part * 2;
        at -= 3;
        digits[at] = b'.';
        digits[at + 1] = TWO_DIGITS[pair];
        digits[at + 2] = TWO_DIGITS[pair + 1];
    }
    let mut integer = size / 100;
    while integer >= 100 {
        let pair = (integer % 100) as usize * 2;
        integer /= 100;
        at -= 2;
        digits[at] = TWO_DIGITS[pair];
        digits[at + 1] = TWO_DIGITS[pair + 1];
    }
    if integer < 10 {
        at -= 1;
        digits[at] = b'0' + integer as u8;
    } else {
        let pair = integer as usize * 2;
        at -= 2;
        digits[at] = TWO_DIGITS[pair];
        digits[at + 1] = TWO_DIGITS[pair + 1];
    }
    if hundredths < 0 {
        at -= 1;
        digits[at] = b'-';
    }
    output.extend_from_slice(&digits[at..]);
}

pub fn list(values: impl IntoIterator<Item = f64>, output: &mut Vec<u8>) {
    let mut values = values.into_iter();
    let Some(first) = values.next() else {
        return;
    };
    number(first, output);
    for value in values {
        output.push(b' ');
        number(value, output);
    }
}

#[inline]
pub fn hex(value: u16) -> [u8; 4] {
    [value >> 12, value >> 8, value >> 4, value].map(|part| DIGITS[usize::from(part & 15)])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(value: f64) -> String {
        let mut output = Vec::new();
        number(value, &mut output);
        String::from_utf8(output).unwrap()
    }

    #[test]
    fn numbers_have_two_digits_after_the_point_and_no_zeros_at_the_end_of_whole_ones() {
        for (value, expected) in [
            (0.0, "0"),
            (-0.0, "0"),
            (12.0, "12"),
            (0.05, "0.05"),
            (1.005, "1"),
            (0.125, "0.13"),
            (-0.125, "-0.13"),
            (0.5, "0.50"),
            (-0.004, "0"),
            (99.999, "100"),
            (1e300, "1000000"),
            (-1e300, "-1000000"),
            (f64::NAN, "0"),
            (f64::INFINITY, "0"),
        ] {
            assert_eq!(text(value), expected, "{value}");
        }
        assert_eq!(hex(0x0AF9), *b"0AF9");
    }
}
