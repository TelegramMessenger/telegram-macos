use crate::limits::{
    MAXIMUM_COLORS, MAXIMUM_KEY_COLOR_NAME_BYTES, MAXIMUM_KEY_COLOR_PAIRS, MAXIMUM_KEY_PATH_LENGTH,
};
use loom_wire_bytes::sha256::digest as sha256_digest;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SourceKind {
    Lottie = 0,
    VideoWebm = 1,
    StillImage = 2,
    Auto = 3,
}

impl SourceKind {
    pub fn from_raw(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::Lottie),
            1 => Some(Self::VideoWebm),
            2 => Some(Self::StillImage),
            3 => Some(Self::Auto),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ColorValue {
    pub key_path: String,
    pub red: f64,
    pub green: f64,
    pub blue: f64,
}

fn clean_channel(value: f64) -> Option<f64> {
    if !value.is_finite() {
        return None;
    }
    let clamped = value.clamp(0.0, 1.0);
    Some(if clamped == 0.0 { 0.0 } else { clamped })
}

impl ColorValue {
    pub fn new(key_path: String, red: f64, green: f64, blue: f64) -> Option<Self> {
        if key_path.is_empty() || key_path.len() > MAXIMUM_KEY_PATH_LENGTH {
            return None;
        }
        Some(Self {
            key_path,
            red: clean_channel(red)?,
            green: clean_channel(green)?,
            blue: clean_channel(blue)?,
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Descriptor {
    pub kind: SourceKind,
    pub content_id: String,
    pub tintable: bool,
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub key_path_colors: Vec<ColorValue>,
    pub mirror: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CanonicalDescriptor {
    pub kind: SourceKind,
    pub content_id: String,
    pub tintable: bool,
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub key_path_colors: Vec<ColorValue>,
    pub mirror: bool,
}

impl Descriptor {
    pub fn canonicalize(&self) -> Option<CanonicalDescriptor> {
        self.with_override_colors(&[])
    }

    pub fn with_override_colors(&self, overrides: &[ColorValue]) -> Option<CanonicalDescriptor> {
        if self.content_id.is_empty() {
            return None;
        }
        if let Some(fitz) = self.fitz_modifier
            && !(0..=4).contains(&fitz)
        {
            return None;
        }
        let color = match self.color {
            Some([r, g, b]) => Some([clean_channel(r)?, clean_channel(g)?, clean_channel(b)?]),
            None => None,
        };
        let mut key_path_colors: Vec<ColorValue> = Vec::new();
        for entry in self.key_path_colors.iter().chain(overrides.iter()) {
            let clean = ColorValue::new(entry.key_path.clone(), entry.red, entry.green, entry.blue)?;
            if let Some(pos) = key_path_colors.iter().position(|c| c.key_path == clean.key_path) {
                key_path_colors.remove(pos);
            }
            key_path_colors.push(clean);
        }
        if key_path_colors.len() > MAXIMUM_COLORS {
            return None;
        }
        Some(CanonicalDescriptor {
            kind: self.kind,
            content_id: self.content_id.clone(),
            tintable: self.tintable,
            fitz_modifier: self.fitz_modifier,
            color,
            key_path_colors,
            mirror: self.mirror,
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ParsedNamedKey {
    pub prefix: String,
    pub name: String,
    pub key_path_colors: Vec<ColorValue>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NamedKeyError {
    NotNamed,
    InvalidSyntax,
}

fn is_forbidden_name_char(ch: char) -> bool {
    ch.is_control() || matches!(ch, ':' | ',' | '[' | ']' | '=')
}

fn parse_hex_byte(pair: &str) -> Option<u8> {
    if !pair.is_ascii() || pair.len() != 2 {
        return None;
    }
    u8::from_str_radix(pair, 16).ok()
}

fn parse_hex_color(hex: &str) -> Option<[f64; 3]> {
    if !hex.is_ascii() || (hex.len() != 6 && hex.len() != 8) {
        return None;
    }
    let r = parse_hex_byte(&hex[0..2])?;
    let g = parse_hex_byte(&hex[2..4])?;
    let b = parse_hex_byte(&hex[4..6])?;
    if hex.len() == 8 {
        let _ = parse_hex_byte(&hex[6..8])?;
    }
    Some([f64::from(r) / 255.0, f64::from(g) / 255.0, f64::from(b) / 255.0])
}

pub fn parse_named_key(raw: &str) -> Result<ParsedNamedKey, NamedKeyError> {
    let has_open = raw.contains('[');
    let has_close = raw.contains(']');
    let (base, key_path_colors) = if has_open || has_close {
        if !has_open || !raw.ends_with(']') {
            return Err(NamedKeyError::InvalidSyntax);
        }
        let open_idx = raw.find('[').ok_or(NamedKeyError::InvalidSyntax)?;
        let base = &raw[..open_idx];
        let inside = &raw[open_idx + 1..raw.len() - 1];
        if inside.is_empty() || inside.contains('[') || inside.contains(']') {
            return Err(NamedKeyError::InvalidSyntax);
        }
        let mut colors = Vec::new();
        for pair in inside.split(',') {
            if pair.is_empty() || colors.len() >= MAXIMUM_KEY_COLOR_PAIRS {
                return Err(NamedKeyError::InvalidSyntax);
            }
            let (path, hex) = pair.split_once('=').ok_or(NamedKeyError::InvalidSyntax)?;
            if path.is_empty()
                || path.len() > MAXIMUM_KEY_COLOR_NAME_BYTES
                || path.chars().any(is_forbidden_name_char)
                || hex.contains('=')
            {
                return Err(NamedKeyError::InvalidSyntax);
            }
            let [red, green, blue] = parse_hex_color(hex).ok_or(NamedKeyError::InvalidSyntax)?;
            let color = ColorValue::new(path.to_owned(), red, green, blue).ok_or(NamedKeyError::InvalidSyntax)?;
            colors.push(color);
        }
        (base, colors)
    } else {
        (raw, Vec::new())
    };
    let had_brackets = has_open || has_close;
    let Some((prefix, name)) = base.split_once('.') else {
        return Err(if had_brackets { NamedKeyError::InvalidSyntax } else { NamedKeyError::NotNamed });
    };
    if prefix.is_empty()
        || name.is_empty()
        || prefix.chars().any(is_forbidden_name_char)
        || name.chars().any(is_forbidden_name_char)
    {
        return Err(NamedKeyError::InvalidSyntax);
    }
    Ok(ParsedNamedKey {
        prefix: prefix.to_owned(),
        name: name.to_owned(),
        key_path_colors,
    })
}

pub fn derive_key(descriptor: &Descriptor) -> Option<String> {
    let canonical = descriptor.canonicalize()?;
    Some(key_for_canonical(&canonical))
}

pub(crate) fn key_for_canonical(canonical: &CanonicalDescriptor) -> String {
    let mut payload = Vec::with_capacity(64 + canonical.content_id.len());
    payload.extend_from_slice(b"fs1");
    payload.push(canonical.kind as u8);
    put_bytes(&mut payload, canonical.content_id.as_bytes());
    payload.push(u8::from(canonical.tintable));
    payload.push(u8::from(canonical.mirror));
    match canonical.fitz_modifier {
        Some(fitz) => {
            payload.push(1);
            payload.extend_from_slice(&fitz.to_le_bytes());
        }
        None => payload.push(0),
    }
    match canonical.color {
        Some(rgb) => {
            payload.push(1);
            for channel in rgb {
                payload.extend_from_slice(&channel.to_bits().to_le_bytes());
            }
        }
        None => payload.push(0),
    }
    payload.extend_from_slice(&(canonical.key_path_colors.len() as u32).to_le_bytes());
    for entry in &canonical.key_path_colors {
        put_bytes(&mut payload, entry.key_path.as_bytes());
        for channel in [entry.red, entry.green, entry.blue] {
            payload.extend_from_slice(&channel.to_bits().to_le_bytes());
        }
    }
    let digest = sha256_digest(&payload);
    let mut out = String::with_capacity(35);
    out.push_str("fs_");
    push_hex(&mut out, &digest[..16]);
    out
}

fn put_bytes(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    out.extend_from_slice(bytes);
}

fn push_hex(out: &mut String, bytes: &[u8]) {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    for &byte in bytes {
        out.push(DIGITS[(byte >> 4) as usize] as char);
        out.push(DIGITS[(byte & 0x0f) as usize] as char);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_have_no_colons_preserve_caller_color_order_and_dedup_last_wins() {
        let base = Descriptor {
            kind: SourceKind::Lottie,
            content_id: "bundle/login:airplane".into(),
            tintable: false,
            fitz_modifier: Some(2),
            color: Some([-0.0, 0.5, 2.0]),
            key_path_colors: vec![
                ColorValue::new("b.**".into(), 0.1, 0.2, 0.3).unwrap(),
                ColorValue::new("a.**".into(), 0.4, 0.5, 0.6).unwrap(),
            ],
            mirror: false,
        };
        let deduped = Descriptor {
            color: Some([0.0, 0.5, 1.0]),
            key_path_colors: vec![
                ColorValue::new("a.**".into(), 0.9, 0.9, 0.9).unwrap(),
                ColorValue::new("b.**".into(), 0.1, 0.2, 0.3).unwrap(),
                ColorValue::new("a.**".into(), 0.4, 0.5, 0.6).unwrap(),
            ],
            ..base.clone()
        };
        let swapped = Descriptor {
            key_path_colors: vec![
                ColorValue::new("a.**".into(), 0.4, 0.5, 0.6).unwrap(),
                ColorValue::new("b.**".into(), 0.1, 0.2, 0.3).unwrap(),
            ],
            ..base.clone()
        };
        let canonical = deduped.canonicalize().unwrap();
        assert_eq!(canonical.key_path_colors.iter().map(|c| c.key_path.as_str()).collect::<Vec<_>>(), vec!["b.**", "a.**"]);
        let k1 = derive_key(&base).unwrap();
        let k2 = derive_key(&deduped).unwrap();
        let k3 = derive_key(&swapped).unwrap();
        assert_eq!(k1, k2);
        assert_ne!(k1, k3);
        assert!(!k1.contains(':'));
        assert!(k1.starts_with("fs_"));

        let diff_fitz = Descriptor { fitz_modifier: Some(3), ..base.clone() };
        let diff_tint = Descriptor { tintable: true, ..base.clone() };
        let diff_mirror = Descriptor { mirror: true, ..base.clone() };
        let diff_kind = Descriptor { kind: SourceKind::VideoWebm, ..base.clone() };
        assert_ne!(k1, derive_key(&diff_fitz).unwrap());
        assert_ne!(k1, derive_key(&diff_tint).unwrap());
        assert_ne!(k1, derive_key(&diff_mirror).unwrap());
        assert_ne!(k1, derive_key(&diff_kind).unwrap());

        assert_eq!(derive_key(&Descriptor { content_id: String::new(), ..base.clone() }), None);
        assert_eq!(derive_key(&Descriptor { fitz_modifier: Some(5), ..base.clone() }), None);
        assert_eq!(derive_key(&Descriptor { color: Some([f64::NAN, 0.0, 0.0]), ..base }), None);
    }

    #[test]
    fn named_key_parses_prefix_name_and_bracket_colors() {
        let plain = parse_named_key("app.duck_empty").unwrap();
        assert_eq!(plain.prefix, "app");
        assert_eq!(plain.name, "duck_empty");
        assert!(plain.key_path_colors.is_empty());

        let cyrillic = parse_named_key("app.device_safari[Com 2.Com 2.Заливка 1=0079FF]").unwrap();
        assert_eq!(cyrillic.prefix, "app");
        assert_eq!(cyrillic.name, "device_safari");
        assert_eq!(cyrillic.key_path_colors.len(), 1);
        assert_eq!(cyrillic.key_path_colors[0].key_path, "Com 2.Com 2.Заливка 1");
        assert!((cyrillic.key_path_colors[0].red - 0.0).abs() < 1e-9);
        assert!((cyrillic.key_path_colors[0].green - 0x79 as f64 / 255.0).abs() < 1e-9);
        assert!((cyrillic.key_path_colors[0].blue - 1.0).abs() < 1e-9);

        let multi = parse_named_key("app.sub.icon[Layer-1.Fill 1=ff0080,Layer-2=112233cc]").unwrap();
        assert_eq!(multi.prefix, "app");
        assert_eq!(multi.name, "sub.icon");
        assert_eq!(multi.key_path_colors.len(), 2);
        assert!((multi.key_path_colors[1].red - 0x11 as f64 / 255.0).abs() < 1e-9);
        assert!((multi.key_path_colors[1].green - 0x22 as f64 / 255.0).abs() < 1e-9);
        assert!((multi.key_path_colors[1].blue - 0x33 as f64 / 255.0).abs() < 1e-9);

        let max_pairs: String = (0..MAXIMUM_KEY_COLOR_PAIRS).map(|i| format!("p{i}=0079FF")).collect::<Vec<_>>().join(",");
        assert_eq!(parse_named_key(&format!("app.ok[{max_pairs}]")).unwrap().key_path_colors.len(), MAXIMUM_KEY_COLOR_PAIRS);
        assert_eq!(parse_named_key(&format!("app.bad[{max_pairs},extra=0079FF]")), Err(NamedKeyError::InvalidSyntax));

        let max_name = "a".repeat(MAXIMUM_KEY_COLOR_NAME_BYTES);
        assert!(parse_named_key(&format!("app.ok[{max_name}=0079FF]")).is_ok());
        assert_eq!(parse_named_key(&format!("app.bad[{}a=0079FF]", max_name)), Err(NamedKeyError::InvalidSyntax));

        let cyr_ok = "я".repeat(MAXIMUM_KEY_COLOR_NAME_BYTES / 2);
        assert!(parse_named_key(&format!("app.ok[{cyr_ok}=0079FF]")).is_ok());
        assert_eq!(parse_named_key(&format!("app.bad[{cyr_ok}a=0079FF]")), Err(NamedKeyError::InvalidSyntax));

        assert_eq!(parse_named_key("fs_deadbeef"), Err(NamedKeyError::NotNamed));
        for bad in [
            "app.x[a=0079FF", "app.x]a=0079FF]", "app.x[a=0079FF]tail", "app.x[[a=0079FF]]",
            "app.x[]", "app.x[a=0079FF,]", "app.x[,a=0079FF]", "app.x[a,b=0079FF]",
            "app.x[a=b=0079FF]", "app.x[a:b=0079FF]", "app.x[=0079FF]", "app.x[a=#0079FF]",
            "app.x[a=0079F]", "app.x[a=0079FFF]", "app.x[a=0079FF0011]", "app.x[a=GGGGGG]",
            "app[a=0079FF]", ".duck", "app.", "app:x.duck", "app.du:ck",
        ] {
            assert_eq!(parse_named_key(bad), Err(NamedKeyError::InvalidSyntax), "{bad}");
        }
    }
}
