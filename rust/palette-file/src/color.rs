use crate::double::double;
use crate::json::{hex_digit, hex_value};
use telegram_characters::{cluster_end, joins_the_last, joins_the_next};

const CHANNELS: [f64; 256] = {
    let mut table = [0.0; 256];
    let mut byte = 0usize;
    while byte < 256 {
        table[byte] = byte as f64 / 255.0;
        byte += 1;
    }
    table
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub red: f64,
    pub green: f64,
    pub blue: f64,
    pub alpha: f64,
}

impl Color {
    pub(crate) fn new(rgb: u32, alpha: f64) -> Color {
        Color {
            red: CHANNELS[(rgb >> 16 & 0xff) as usize],
            green: CHANNELS[(rgb >> 8 & 0xff) as usize],
            blue: CHANNELS[(rgb & 0xff) as usize],
            alpha,
        }
    }

    pub(crate) fn darker(self, amount: f64) -> Color {
        let (hue, saturation, brightness) = self.hsb();
        from_hsb(hue, saturation, brightness * (1.0 + -amount), self.alpha)
    }

    pub fn hsb(self) -> (f64, f64, f64) {
        let Color { red, green, blue, .. } = self;
        let high = max(max(red, green), blue);
        let range = high - min(min(red, green), blue);
        if range.is_nan() || range <= 1e-5 {
            return (0.0, 0.0, high);
        }
        let sector = if high == red {
            (green - blue) / range
        } else if high == green {
            (blue - red) / range + 2.0
        } else {
            (red - green) / range + 4.0
        };
        ((if sector <= 0.0 { sector + 6.0 } else { sector }) / 6.0, range / high, high)
    }

    pub fn lightness(self) -> f64 {
        0.2126 * self.red + 0.7152 * self.green + 0.0722 * self.blue
    }

    pub(crate) fn channels(self) -> [f64; 3] {
        [self.red, self.green, self.blue]
    }
}

// Swift's `max` and `min`, which differ from `f64::max` for NaN.
pub(crate) fn max(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

pub(crate) fn min(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

pub(crate) fn from_hsb(hue: f64, saturation: f64, brightness: f64, alpha: f64) -> Color {
    let sector = (if hue >= 1.0 { 0.0 } else { max(0.0, hue) }) * 6.0;
    let fraction = sector - sector.floor();
    let low = brightness * (1.0 - saturation);
    let falling = brightness * (1.0 - saturation * fraction);
    let rising = brightness * (1.0 - saturation * (1.0 - fraction));
    let (red, green, blue) = match sector as usize {
        0 => (brightness, rising, low),
        1 => (falling, brightness, low),
        2 => (low, brightness, rising),
        3 => (low, falling, brightness),
        4 => (rising, low, brightness),
        _ => (brightness, low, falling),
    };
    let clamp = |value| max(0.0, min(1.0, value));
    Color { red: clamp(red), green: clamp(green), blue: clamp(blue), alpha }
}

/// A color of a palette file: `#rrggbb`, `#rrggbb:alpha` or `darker(#rrggbb, amount)`.
pub fn color(text: &str) -> Option<Color> {
    match text.strip_prefix('#') {
        Some(rest) => hex(rest),
        None => darker(text),
    }
}

fn hex(rest: &str) -> Option<Color> {
    let bytes = rest.as_bytes();
    let &[d0, d1, d2, d3, d4, d5] = bytes.first_chunk::<6>()?;
    let v = [hex_value(d0), hex_value(d1), hex_value(d2), hex_value(d3), hex_value(d4), hex_value(d5)];
    if (v[0] | v[1] | v[2] | v[3] | v[4] | v[5]) < 0 {
        return None;
    }
    let rgb = (u32::from(v[0] as u8) << 20)
        | (u32::from(v[1] as u8) << 16)
        | (u32::from(v[2] as u8) << 12)
        | (u32::from(v[3] as u8) << 8)
        | (u32::from(v[4] as u8) << 4)
        | u32::from(v[5] as u8);
    match bytes.get(6) {
        None => Some(Color::new(rgb, 1.0)),
        Some(b':') => {
            let alpha = double(&rest[7..])?;
            (0.0..=1.0).contains(&alpha).then(|| Color::new(rgb, alpha))
        }
        Some(_) => None,
    }
}

/// The colors of `PaletteFile.patched`, where `#rrggbbaa` carries its alpha as two digits; what is no color is left out.
pub fn patched<'a>(colors: &[(&'a str, &str)]) -> Vec<(&'a str, Color)> {
    let read = |value: &str| eight_digits(value).unwrap_or_else(|| color(value));
    colors.iter().filter_map(|&(key, value)| Some((key, read(value)?))).collect()
}

// `None`: not this form, so the value is read as it stands.
fn eight_digits(value: &str) -> Option<Option<Color>> {
    if !starts(value, "#") {
        return None;
    }
    let digits = &value[1..];
    let mut starts_of = [0; 8];
    let mut at = 0;
    for start in &mut starts_of {
        if at == digits.len() {
            return None;
        }
        *start = at;
        at = cluster_end(digits, at);
    }
    let last = &digits.as_bytes()[starts_of[6]..];
    if at != digits.len() || starts_of[7] - starts_of[6] != 1 || last.len() != 2 {
        return None;
    }
    let alpha = hex_digit(last[0])? << 4 | hex_digit(last[1])?;
    let six = &digits[..starts_of[6]];
    Some(match hex(six) {
        Some(color) if six.len() == 6 => Some(Color { alpha: f64::from(alpha) / 255.0, ..color }),
        _ => None,
    })
}

/// Foundation's `CharacterSet.whitespaces`.
pub(crate) fn is_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

// Swift compares whole characters: a bracket or a comma with a mark on it is another one.
pub(crate) fn stands_alone(text: &str, at: usize) -> bool {
    !text[..at].chars().next_back().is_some_and(joins_the_next)
        && !text[at + 1..].chars().next().is_some_and(joins_the_last)
}

fn darker(text: &str) -> Option<Color> {
    let inner = text.strip_prefix("darker(")?.strip_suffix(')')?;
    if !stands_alone(text, 6) || !stands_alone(text, text.len() - 1) {
        return None;
    }
    let mut commas = inner.match_indices(',').map(|(at, _)| at + 7).filter(|&at| stands_alone(text, at));
    let comma = commas.next()?;
    if commas.next().is_some() {
        return None;
    }
    let base = hex(text[7..comma].trim_matches(is_space).strip_prefix('#')?)?;
    let amount = double(text[comma + 1..text.len() - 1].trim_matches(is_space))?;
    amount.is_finite().then(|| base.darker(amount))
}

fn starts(text: &str, prefix: &str) -> bool {
    text.starts_with(prefix) && cluster_end(text, prefix.len() - 1) == prefix.len()
}

pub(crate) fn is_link(text: &str) -> bool {
    ["t.me/bg/", "https://t.me/bg/", "http://t.me/bg/"].iter().any(|prefix| {
        text.get(..prefix.len()).is_some_and(|head| head.eq_ignore_ascii_case(prefix))
            && cluster_end(text, prefix.len() - 1) == prefix.len()
    })
}

/// `PlatformColor(hexString:)`, which reads a wallpaper's color more freely than a color of the list.
pub(crate) fn literal(text: &str) -> Option<Color> {
    if let Some(colon) = text.match_indices(':').map(|(at, _)| at).find(|&at| stands_alone(text, at)) {
        let (color, alpha) = (&text[..colon], &text[colon + 1..]);
        let six = color.len() == 7 && color.starts_with('#') && color[1..].bytes().all(|byte| byte.is_ascii_hexdigit());
        if !six || alpha.len() != 4 || !(alpha == "1.00" || starts(alpha, "0.")) {
            return None;
        }
        return Some(Color::new(rgba(color)? >> 8, double(alpha)?));
    }
    let value = rgba(text)?;
    Some(Color::new(value >> 8, f64::from(value & 0xff) / 255.0))
}

fn rgba(literal: &str) -> Option<u32> {
    let bytes = literal.as_bytes();
    if !(7..=9).contains(&bytes.len()) || !bytes.iter().all(|&byte| byte == b'#' || hex_digit(byte).is_some()) {
        return None;
    }
    let scan = |bytes: &[u8]| bytes.iter().map_while(|&byte| hex_digit(byte)).reduce(|value, digit| value << 4 | digit);
    let rgb = scan(&bytes[usize::from(bytes[0] == b'#')..7])?;
    let alpha = if bytes.len() == 9 { scan(&bytes[7..]).unwrap_or(0) } else { 0xff };
    Some(rgb << 8 | alpha)
}
