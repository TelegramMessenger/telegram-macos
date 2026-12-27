#![forbid(unsafe_code)]

pub mod key_paths;
mod unicode;

pub const MAXIMUM_JSON_SIZE: usize = 32 * 1024 * 1024;

#[derive(Clone, Copy, Debug)]
pub struct Options {
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub maximum_output_size: usize,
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
    if !(1..=MAXIMUM_JSON_SIZE).contains(&data.len())
        || !(1..=MAXIMUM_JSON_SIZE).contains(&limit)
        || options.fitz_modifier.is_some_and(|i| !(0..=4).contains(&i))
        || options.color.is_some_and(|rgb| rgb.iter().any(|c| !(0.0..=1.0).contains(c)))
    {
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
    if let Some(rgb) = options.color {
        let fixed = replacement(rgb);
        replace(compact(text), limit, fixed.len(), |_| Some(&fixed))
    } else if let Some(index) = options.fitz_modifier {
        let palette = PALETTES[index as usize].map(|value| replacement(components(value)));
        let longest = palette.iter().map(String::len).max()?;
        replace(compact(text), limit, longest, |fields| Some(&palette[original(fields)?]))
    } else {
        Some(text.to_owned())
    }
}

fn compact(text: &str) -> String {
    if text.is_ascii() {
        let mut bytes = text.as_bytes().to_vec();
        let mut kept = 0;
        for byte in text.bytes() {
            bytes[kept] = byte;
            kept += usize::from(byte != b' ');
        }
        bytes.truncate(kept);
        return String::from_utf8(bytes).unwrap();
    }
    let mut result = String::with_capacity(text.len());
    let mut start = 0;
    for (i, byte) in text.bytes().enumerate() {
        if byte == b' ' {
            if text.as_bytes().get(i + 1).is_some_and(|b| !b.is_ascii())
                && text[i + 1..].chars().next().is_some_and(unicode::preserves_space)
            {
                continue;
            }
            result.push_str(&text[start..i]);
            start = i + 1;
        }
    }
    result.push_str(&text[start..]);
    result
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
    text: String,
    limit: usize,
    longest: usize,
    select: impl Fn([&str; 4]) -> Option<&'a str>,
) -> Option<String> {
    let mut output = String::new();
    let mut cursor = 0;
    for (bracket, _) in text.match_indices('[') {
        if !text.as_bytes()[..bracket + 1].ends_with(KEY.as_bytes()) {
            continue;
        }
        let Some((values, length)) = fields(&text[bracket + 1..]) else { continue };
        let Some(color) = select(values) else { continue };
        let prefix = &text[cursor..bracket + 1 - KEY.len()];
        if prefix.len() + color.len() > limit - output.len() {
            return None;
        }
        if cursor == 0 {
            let shortest = KEY.len() + 8;
            output.reserve(limit.min(text.len() + text.len() / shortest * (longest - shortest)));
        }
        output.push_str(prefix);
        output.push_str(color);
        cursor = bracket + 1 + length;
    }
    if cursor == 0 {
        return Some(text);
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
