const FIRST_CODE: i32 = 0x80;
const FIRST_BIAS: i32 = 72;
const BASE: i32 = 36;
const LEAST: i32 = 1;
const MOST: i32 = 26;
const SKEW: i32 = 38;
const DAMP: i32 = 700;

fn threshold(position: i32, bias: i32) -> i32 {
    (position - bias).clamp(LEAST, MOST)
}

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

fn digit(value: i32) -> char {
    char::from(if value < MOST { b'a' + value as u8 } else { b'0' + (value - MOST) as u8 })
}

fn value(digit: u8) -> Option<i32> {
    match digit {
        b'a'..=b'z' => Some(i32::from(digit - b'a')),
        b'0'..=b'9' => Some(i32::from(digit - b'0') + MOST),
        _ => None,
    }
}

pub(crate) fn encoded(label: &str, result: &mut String) -> Option<()> {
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
                let (mut rest, mut position) = (delta, BASE);
                while rest >= threshold(position, bias) {
                    let least = threshold(position, bias);
                    result.push(digit(least + (rest - least) % (BASE - least)));
                    rest = (rest - least) / (BASE - least);
                    position += BASE;
                }
                result.push(digit(rest));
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

pub(crate) fn decoded(code: &str) -> Option<String> {
    let (basic, code_bytes) = match code.rsplit_once('-') {
        Some((basic, rest)) if !basic.is_empty() => (basic, rest),
        _ => ("", code),
    };
    if !basic.is_ascii() {
        return None;
    }
    let mut text: Vec<char> = basic.chars().collect();
    let mut digits = code_bytes.bytes();
    let (mut code, mut place, mut bias) = (FIRST_CODE, 0_i32, FIRST_BIAS);
    while digits.len() > 0 {
        let (before, mut weight, mut position) = (place, 1_i32, BASE);
        loop {
            let digit = value(digits.next()?)?;
            place = place.checked_add(digit.checked_mul(weight)?)?;
            let least = threshold(position, bias);
            if digit < least {
                break;
            }
            weight = weight.checked_mul(BASE - least)?;
            position += BASE;
        }
        let count = text.len() as i32 + 1;
        bias = bias_after(place - before, count, before == 0);
        code = code.checked_add(place / count)?;
        text.insert((place % count) as usize, char::from_u32(code as u32)?);
        place = place % count + 1;
    }
    Some(text.into_iter().collect())
}
