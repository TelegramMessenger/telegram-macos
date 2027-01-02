const FIRST_CODE: i32 = 0x80;
const FIRST_BIAS: i32 = 72;
const BASE: i32 = 36;
const LEAST: i32 = 1;
const MOST: i32 = 26;
const SKEW: i32 = 38;
const DAMP: i32 = 700;

const DIGITS: &[u8; 36] = b"abcdefghijklmnopqrstuvwxyz0123456789";

const fn build_digit_values() -> [i8; 256] {
    let mut table = [-1i8; 256];
    let mut i = 0u8;
    while i < 26 {
        table[(b'a' + i) as usize] = i as i8;
        i += 1;
    }
    let mut j = 0u8;
    while j < 10 {
        table[(b'0' + j) as usize] = (MOST as u8 + j) as i8;
        j += 1;
    }
    table
}

const DIGIT_VALUES: [i8; 256] = build_digit_values();

#[inline(always)]
fn threshold(position: i32, bias: i32) -> i32 {
    (position - bias).clamp(LEAST, MOST)
}

#[inline]
fn bias_after(delta: i32, count: i32, is_first: bool) -> i32 {
    let mut delta = if is_first { delta / DAMP } else { delta / 2 };
    delta += delta / count;
    let mut rounds = 0;
    while delta > (BASE - LEAST) * MOST / 2 {
        delta /= BASE - LEAST;
        rounds += BASE;
    }
    rounds + (BASE - LEAST + 1) * delta / (delta + SKEW)
}

#[inline(always)]
fn digit(value: i32) -> char {
    char::from(DIGITS[value as usize])
}

#[inline(always)]
fn value(byte: u8) -> Option<i32> {
    let v = DIGIT_VALUES[byte as usize];
    (v >= 0).then_some(i32::from(v))
}

#[inline(always)]
fn emit_delta(mut rest: i32, bias: i32, result: &mut String) {
    let mut position = BASE;
    loop {
        let least = threshold(position, bias);
        if rest < least {
            result.push(digit(rest));
            return;
        }
        let span = BASE - least;
        result.push(digit(least + (rest - least) % span));
        rest = (rest - least) / span;
        position += BASE;
    }
}

fn encoded_long(label: &str, result: &mut String) -> Option<()> {
    let start = result.len();
    result.extend(label.chars().filter(char::is_ascii));
    let basic = (result.len() - start) as i32;
    if basic > 0 {
        result.push('-');
    }
    let count = label.chars().count() as i32;
    let (mut code, mut delta, mut bias, mut handled) = (FIRST_CODE, 0_i32, FIRST_BIAS, basic);
    while handled < count {
        let next = label.chars().map(|character| character as i32).filter(|&next| next >= code).min()?;
        delta = delta.checked_add((next - code).checked_mul(handled + 1)?)?;
        code = next;
        for character in label.chars().map(|character| character as i32) {
            if character < code {
                delta += 1;
            }
            if character == code {
                emit_delta(delta, bias, result);
                bias = bias_after(delta, handled + 1, handled == basic);
                delta = 0;
                handled += 1;
            }
        }
        delta += 1;
        code += 1;
    }
    Some(())
}

pub(crate) fn encoded(label: &str, result: &mut String) -> Option<()> {
    let start = result.len();
    let mut non_basic = [0_u32; 63];
    let mut non_basic_len = 0usize;
    let mut mask = 0_u64;
    let mut count = 0usize;
    for character in label.chars() {
        if count == 63 {
            result.truncate(start);
            return encoded_long(label, result);
        }
        if character.is_ascii() {
            result.push(character);
            mask |= 1_u64 << count;
        } else {
            non_basic[non_basic_len] = ((character as u32) << 6) | (count as u32);
            non_basic_len += 1;
        }
        count += 1;
    }
    let basic = (count - non_basic_len) as i32;
    if basic > 0 {
        result.push('-');
    }
    let entries = &mut non_basic[..non_basic_len];
    if entries.is_empty() {
        return Some(());
    }
    if entries.len() > 1 {
        let mut sorted = true;
        for i in 1..entries.len() {
            if entries[i] < entries[i - 1] {
                sorted = false;
                break;
            }
        }
        if !sorted {
            for i in 1..entries.len() {
                let item = entries[i];
                let mut j = i;
                while j > 0 && entries[j - 1] > item {
                    entries[j] = entries[j - 1];
                    j -= 1;
                }
                entries[j] = item;
            }
        }
    }
    let (mut code, mut delta, mut bias, mut handled) = (FIRST_CODE, 0_i32, FIRST_BIAS, basic);
    let mut idx = 0usize;
    while idx < entries.len() {
        let next = (entries[idx] >> 6) as i32;
        delta = delta.checked_add((next - code).checked_mul(handled + 1)?)?;
        code = next;
        let mut prev = 0usize;
        while idx < entries.len() && (entries[idx] >> 6) as i32 == next {
            let pos = (entries[idx] & 63) as usize;
            let range_mask = ((1_u64 << pos) - 1) & (!0_u64 << prev);
            delta += (mask & range_mask).count_ones() as i32;
            emit_delta(delta, bias, result);
            bias = bias_after(delta, handled + 1, handled == basic);
            delta = 0;
            handled += 1;
            mask |= 1_u64 << pos;
            prev = pos + 1;
            idx += 1;
        }
        delta += (mask >> prev).count_ones() as i32 + 1;
        code += 1;
    }
    Some(())
}

pub(crate) fn decoded_into(code: &str, out: &mut [char; 64]) -> Option<usize> {
    let (basic, code_bytes) = match code.rsplit_once('-') {
        Some((basic, rest)) if !basic.is_empty() => (basic, rest),
        _ => ("", code),
    };
    if !basic.is_ascii() || basic.len() > out.len() {
        return None;
    }
    let mut len = basic.len();
    for (slot, &byte) in out[..len].iter_mut().zip(basic.as_bytes()) {
        *slot = char::from(byte);
    }
    let bytes = code_bytes.as_bytes();
    let mut at = 0usize;
    let (mut code_point, mut place, mut bias) = (FIRST_CODE, 0_i32, FIRST_BIAS);
    while at < bytes.len() {
        if len >= out.len() {
            return None;
        }
        let (before, mut weight, mut position) = (place, 1_i32, BASE);
        loop {
            let digit = value(*bytes.get(at)?)?;
            at += 1;
            place = place.checked_add(digit.checked_mul(weight)?)?;
            let least = threshold(position, bias);
            if digit < least {
                break;
            }
            weight = weight.checked_mul(BASE - least)?;
            position += BASE;
        }
        let count = len as i32 + 1;
        bias = bias_after(place - before, count, before == 0);
        code_point = code_point.checked_add(place / count)?;
        let ch = char::from_u32(code_point as u32)?;
        let insert_at = (place % count) as usize;
        out.copy_within(insert_at..len, insert_at + 1);
        out[insert_at] = ch;
        len += 1;
        place = insert_at as i32 + 1;
    }
    Some(len)
}
