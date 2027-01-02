#![forbid(unsafe_code)]

use std::borrow::Cow;

pub mod key_paths;
mod unicode;

pub const MAXIMUM_JSON_SIZE: usize = 32 * 1024 * 1024;

#[derive(Clone, Copy, Debug)]
pub struct Options {
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub maximum_output_size: usize,
}

impl Options {
    pub fn is_valid(&self) -> bool {
        (1..=MAXIMUM_JSON_SIZE).contains(&self.maximum_output_size)
            && self.fitz_modifier.is_none_or(|i| (0..=4).contains(&i))
            && self.color.is_none_or(|rgb| rgb.iter().all(|c| (0.0..=1.0).contains(c)))
    }
}

impl Default for Options {
    fn default() -> Self {
        Self { fitz_modifier: None, color: None, maximum_output_size: 8 * 1024 * 1024 }
    }
}

pub fn prepare_lottie_input(
    data: &[u8],
    options: Options,
    inflate_gzip: impl FnOnce(&[u8], usize) -> Option<Vec<u8>>,
) -> Option<String> {
    let limit = options.maximum_output_size;
    if !(1..=MAXIMUM_JSON_SIZE).contains(&data.len()) || !options.is_valid() {
        return None;
    }
    let inflated;
    let decoded = if data.starts_with(&[0x1f, 0x8b]) {
        inflated = inflate_gzip(data, limit)?;
        &inflated[..]
    } else {
        data
    };
    if decoded.len() > limit {
        return None;
    }
    let text = std::str::from_utf8(decoded).ok()?;
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    if options.color.is_none() && options.fitz_modifier.is_none() {
        return Some(text.to_owned());
    }
    let text = compact(text);
    if let Some(rgb) = options.color {
        let fixed = replacement(rgb);
        replace(text, limit, fixed.len(), |_| Some(&fixed))
    } else {
        let palette = PALETTES[options.fitz_modifier? as usize].map(|value| replacement(components(value)));
        let longest = palette.iter().map(String::len).max()?;
        replace(text, limit, longest, |fields| Some(&palette[original(fields)?]))
    }
}

const EACH: u64 = 0x0101_0101_0101_0101;
const HIGH: u64 = EACH * 0x80;

#[inline(always)]
fn has_byte(word: u64, byte: u8) -> u64 {
    let low = !HIGH;
    let other = word ^ (EACH * u64::from(byte));
    !(((other & low) + low) | other | low)
}

#[inline(always)]
fn has_at_most_space(word: u64) -> u64 {
    word.wrapping_sub(EACH * 0x21) & !word & HIGH
}

#[inline(always)]
fn is_removable(byte: u8, object: bool) -> bool {
    byte == b' ' || (object && matches!(byte, b'\t' | b'\r' | b'\n'))
}

fn compact(text: &str) -> Cow<'_, str> {
    let bytes = text.as_bytes();
    let object = bytes.iter().find(|b| !matches!(b, b' ' | b'\t' | b'\r' | b'\n')) == Some(&b'{');
    let mut result = String::new();
    let mut start = 0;
    let mut quoted = false;
    let mut i = 0;
    while i < bytes.len() {
        let mut byte = bytes[i];
        if quoted {
            if byte == b'"' {
                quoted = false;
            } else if byte == b'\\' {
                i += 1;
            }
            i += 1;
            continue;
        }
        if byte > b' ' && byte != b'"' {
            i += 1;
            while let Some(chunk) = bytes.get(i..).and_then(|slice| slice.first_chunk::<8>()) {
                let word = u64::from_le_bytes(*chunk);
                let hit = has_byte(word, b'"') | has_at_most_space(word);
                if hit != 0 {
                    i += (hit.trailing_zeros() / 8) as usize;
                    break;
                }
                i += 8;
            }
            if i >= bytes.len() {
                break;
            }
            byte = bytes[i];
        }
        if byte == b'"' {
            quoted = true;
            i += 1;
        } else if is_removable(byte, object) {
            let drop_start = i;
            i += 1;
            while i < bytes.len() && is_removable(bytes[i], object) {
                i += 1;
            }
            let mut drop_end = i;
            if bytes[i - 1] == b' '
                && bytes.get(i).is_some_and(|next| !next.is_ascii())
                && text[i..].chars().next().is_some_and(unicode::preserves_space)
            {
                drop_end = i - 1;
                if drop_end == drop_start {
                    continue;
                }
            }
            if result.is_empty() {
                result.reserve(text.len());
            }
            result.push_str(&text[start..drop_start]);
            start = drop_end;
        } else {
            i += 1;
        }
    }
    if start == 0 {
        return Cow::Borrowed(text);
    }
    result.push_str(&text[start..]);
    Cow::Owned(result)
}

const KEY: &str = "\"k\":[";

fn fields(text: &str) -> Option<([&str; 4], usize)> {
    let mut end = 0;
    let mut values = [""; 4];
    for (value, delimiter) in values.iter_mut().zip(b",,,]") {
        let start = end;
        loop {
            match *text.as_bytes().get(end)? {
                b'0'..=b'9' | b'.' => end += 1,
                b'e' | b'E' if end > start => {
                    end += 1;
                    if matches!(text.as_bytes().get(end), Some(b'+' | b'-')) {
                        end += 1;
                    }
                    while text.as_bytes().get(end).is_some_and(u8::is_ascii_digit) {
                        end += 1;
                    }
                    if text.as_bytes().get(end) != Some(delimiter) || !number(&text[start..end])?.is_finite() {
                        return None;
                    }
                    break;
                }
                b if b == *delimiter && end > start => break,
                128.. => {
                    let c = text[end..].chars().next()?;
                    if !unicode::decimal(c) {
                        return None;
                    }
                    end += c.len_utf8();
                }
                _ => return None,
            }
        }
        *value = &text[start..end];
        end += 1;
    }
    Some((values, end))
}

fn replace<'a>(
    text: Cow<'_, str>,
    limit: usize,
    longest: usize,
    select: impl Fn([&str; 4]) -> Option<&'a str>,
) -> Option<String> {
    let bytes = text.as_bytes();
    let mut output = String::new();
    let mut cursor = 0;
    let mut i = KEY.len() - 1;
    while i < bytes.len() {
        while let Some(chunk) = bytes.get(i..).and_then(|slice| slice.first_chunk::<8>()) {
            let hit = has_byte(u64::from_le_bytes(*chunk), b'[');
            if hit != 0 {
                i += (hit.trailing_zeros() / 8) as usize;
                break;
            }
            i += 8;
        }
        if i >= bytes.len() {
            break;
        }
        if bytes[i] == b'['
            && bytes[i - 4..i] == *b"\"k\":"
            && let Some((values, length)) = fields(&text[i + 1..])
            && let Some(color) = select(values)
        {
            let start = i - 4;
            let prefix = &text[cursor..start];
            if prefix.len() + color.len() > limit - output.len() {
                return None;
            }
            if cursor == 0 {
                let shortest = KEY.len() + 8;
                output.reserve(limit.min(text.len() + text.len() / shortest * (longest - shortest)));
            }
            output.push_str(prefix);
            output.push_str(color);
            cursor = i + 1 + length;
            i = cursor + KEY.len() - 1;
            continue;
        }
        i += 1;
    }
    if cursor == 0 {
        return Some(text.into_owned());
    }
    if text.len() - cursor > limit - output.len() {
        return None;
    }
    output.push_str(&text[cursor..]);
    Some(output)
}

const ORIGINALS: [u32; 4] = [0xf77e41, 0xffb139, 0xffd140, 0xffdf79];
const PALETTES: [[u32; 4]; 5] = [
    [0xca907a, 0xedc5a5, 0xf7e3c3, 0xfbefd6],
    [0xaa7c60, 0xc8a987, 0xddc89f, 0xe6d6b2],
    [0x8c6148, 0xad8562, 0xc49e76, 0xd4b188],
    [0x6e3c2c, 0x925a34, 0xa16e46, 0xac7a52],
    [0x291c12, 0x472a22, 0x573b30, 0x68493c],
];

fn components(value: u32) -> [f64; 3] {
    [16, 8, 0].map(|shift| f64::from((value >> shift) & 255) / 255.0)
}

const LONGEST_NUMBER: usize = 16_384;

fn number(text: &str) -> Option<f64> {
    if text.len() > LONGEST_NUMBER {
        return None;
    }
    text.parse().ok()
}

fn original([r, g, b, a]: [&str; 4]) -> Option<usize> {
    if (number(a)? - 1.0).abs() >= 0.01 {
        return None;
    }
    let rgb = [number(r)?, number(g)?, number(b)?];
    ORIGINALS.iter().position(|&value| rgb.into_iter().zip(components(value)).all(|(x, y)| (x - y).abs() < 0.01))
}

fn swift_double(value: f64) -> String {
    let shortest = format!("{value:?}");
    let mantissa = shortest.split('e').next().unwrap();
    let precision = mantissa.split_once('.').map_or(0, |(_, digits)| digits.len());
    let rounded = if shortest.contains('e') { format!("{value:.precision$e}") } else { format!("{value:.precision$}") };
    let decimal = if rounded == shortest || rounded.parse() == Ok(value) { rounded } else { shortest };
    if let Some((number, exponent)) = decimal.split_once("e-") {
        return format!("{number}e-{exponent:0>2}");
    }
    decimal
}

fn replacement(rgb: [f64; 3]) -> String {
    let [r, g, b] = rgb.map(swift_double);
    format!("{KEY}{r},{g},{b},1]")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compact_preserves_and_strips_expected_bytes() {
        assert!(matches!(compact("{\"a\":1,\"b\":\"x y\"}"), Cow::Borrowed(_)));
        assert!(matches!(compact("0123456789abcdef0123456789"), Cow::Borrowed(_)));
        assert!(matches!(compact("{\"k\":[1,2,3,4],\"long\":\"a \\\"b\\\\c\"}"), Cow::Borrowed(_)));
        assert_eq!(
            compact("{\n\t  \"nm\": \"keep  spaces \\\"here\\\"\",\r\n  \"a\": 1  }").as_ref(),
            "{\"nm\":\"keep  spaces \\\"here\\\"\",\"a\":1}"
        );
        assert_eq!(compact("[\n\t \"a\": 1  ]").as_ref(), "[\n\t\"a\":1]");
        assert_eq!(compact("{ \u{0301}").as_ref(), "{ \u{0301}");
        assert_eq!(compact("{\n  \u{0301}").as_ref(), "{ \u{0301}");
        assert_eq!(compact("{ \u{00e9}").as_ref(), "{\u{00e9}");
        assert_eq!(compact("{\"x\":\x012345678,\"k\":1}").as_ref(), "{\"x\":\x012345678,\"k\":1}");
        assert_eq!(compact("\"trailing\\").as_ref(), "\"trailing\\");
        assert_eq!(compact("{   ").as_ref(), "{");
        assert_eq!(compact("").as_ref(), "");
    }

    #[test]
    fn replace_handles_short_and_adjacent_keys() {
        let fixed = Options { color: Some([0.5, 0.5, 0.5]), ..Options::default() };
        assert_eq!(prepare_lottie_input(b"{\"a\":1}", fixed, |_, _| None).as_deref(), Some("{\"a\":1}"));
        assert_eq!(prepare_lottie_input(b"[]", fixed, |_, _| None).as_deref(), Some("[]"));
        let adjacent = b"{\"k\":[0,0,0,1],\"x\":[1,2,3],\"k\":[1,1,1,1]}";
        assert_eq!(
            prepare_lottie_input(adjacent, fixed, |_, _| None).as_deref(),
            Some("{\"k\":[0.5,0.5,0.5,1],\"x\":[1,2,3],\"k\":[0.5,0.5,0.5,1]}")
        );
        let tiny_limit = Options { color: Some([0.25, 0.5, 0.75]), maximum_output_size: 16, ..Options::default() };
        assert_eq!(prepare_lottie_input(b"{\"k\":[0,0,0,1]}", tiny_limit, |_, _| None), None);
    }
}
