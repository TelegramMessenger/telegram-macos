const DIGITS: &[u8; 16] = b"0123456789ABCDEF";

pub fn whole(value: usize, output: &mut Vec<u8>) {
    let mut digits = [0; 20];
    let (mut at, mut rest) = (digits.len(), value);
    loop {
        at -= 1;
        digits[at] = b'0' + (rest % 10) as u8;
        rest /= 10;
        if rest == 0 {
            return output.extend_from_slice(&digits[at..]);
        }
    }
}

pub fn number(value: f64, output: &mut Vec<u8>) {
    if !value.is_finite() {
        return output.push(b'0');
    }
    let scaled = value.clamp(-1_000_000.0, 1_000_000.0) * 100.0;
    let cut = scaled as i64;
    let rest = scaled - cut as f64;
    let hundredths = cut + i64::from(rest >= 0.5) - i64::from(rest <= -0.5);
    if hundredths < 0 {
        output.push(b'-');
    }
    let size = hundredths.unsigned_abs() as usize;
    whole(size / 100, output);
    let part = size % 100;
    if part != 0 {
        output.push(b'.');
        if part < 10 {
            output.push(b'0');
        }
        whole(part, output);
    }
}

pub fn list(values: impl IntoIterator<Item = f64>, output: &mut Vec<u8>) {
    for (index, value) in values.into_iter().enumerate() {
        if index > 0 {
            output.push(b' ');
        }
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
