use crate::Rgb;
use telegram_characters::cluster_end;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Problem {
    Hidden,
    Transparent,
    Transformed,
    Scrolled,
    Clipped,
    TooSmall,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    NonAsciiSlot,
    HexadecimalSize,
    InvalidImage,
    InvalidGrid,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Prefix([u8; 2]);

impl Prefix {
    pub fn parse(raw: &str) -> Option<Self> {
        let bytes = raw.as_bytes();
        if !(1..=2).contains(&bytes.len()) || !bytes.iter().all(|b| b"/!>:$#.\\".contains(b)) {
            return None;
        }
        Some(Self([bytes[0], bytes.get(1).copied().unwrap_or(0)]))
    }

    pub fn strip(self, mut text: &str) -> Option<&str> {
        for byte in self.0 {
            if byte == 0 {
                break;
            }
            if text.as_bytes().first() != Some(&byte) || cluster_end(text, 0) != 1 {
                return None;
            }
            text = &text[1..];
        }
        Some(text)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Slot {
    pub glass: bool,
    pub monospaced: bool,
    pub size: f64,
    pub text: Option<Rgb>,
    pub placeholder: Option<Rgb>,
    pub accent: Option<Rgb>,
    pub prefix: Option<Prefix>,
}

impl Default for Slot {
    fn default() -> Self {
        Self { glass: false, monospaced: false, size: 13., text: None, placeholder: None, accent: None, prefix: None }
    }
}

impl Slot {
    pub fn parse(name: &str) -> Result<Option<Self>, Refusal> {
        if !name.is_ascii() {
            return Err(Refusal::NonAsciiSlot);
        }
        let Some(fields) = name.strip_prefix("composer:") else { return Ok(None) };
        if name.len() > 256 {
            return Ok(Some(Self::default()));
        }
        let mut fields = fields.split(';');
        let mut field = || fields.next().unwrap_or_default();
        let glass = field() == "glass";
        let monospaced = field() == "monospaced";
        let size = field();
        if size.trim_start_matches(['+', '-']).as_bytes().get(..2).is_some_and(|s| s.eq_ignore_ascii_case(b"0x")) {
            return Err(Refusal::HexadecimalSize);
        }
        let size = size.parse::<f64>().ok().filter(|v| v.is_finite()).unwrap_or(13.).clamp(11., 18.);
        Ok(Some(Self {
            glass,
            monospaced,
            size,
            text: color(field()),
            placeholder: color(field()),
            accent: color(field()),
            prefix: Prefix::parse(field()),
        }))
    }

    pub fn minimum_size(&self) -> (f64, f64) {
        if self.glass { (200., 36.) } else { (160., (self.size + 8.).max(20.)) }
    }
}

fn color(text: &str) -> Option<Rgb> {
    let digits = text.strip_prefix('#')?;
    if digits.len() != 6 && !(digits.len() == 8 && digits[6..].eq_ignore_ascii_case("ff")) {
        return None;
    }
    let digits = &digits[..6];
    if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let value = u32::from_str_radix(digits, 16).ok()?;
    Some(Rgb([value >> 16, (value >> 8) & 255, value & 255].map(|v| f64::from(v) / 255.)))
}
