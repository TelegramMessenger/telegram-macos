use loom_mini_app_rules::{
    json::{self, Json, Number},
    text::{script_string, trimmed},
};
use loom_strings::{characters, equal, order};

pub const MAX_MANIFEST_BYTES: usize = 16 << 10;
pub const MAX_SOURCE_BYTES: usize = 256 << 10;
pub const MAX_ICON_BYTES: usize = 256 << 10;
pub const MAX_TITLE_CHARACTERS: usize = 48;
pub const MAX_PERMISSIONS: usize = 16;
pub const DEFAULT_WIDTH: i64 = 360;
pub const DEFAULT_HEIGHT: i64 = 520;

#[derive(Debug, PartialEq, Eq)]
pub enum Failure {
    InvalidId,
    InvalidTitle,
    UnknownPermission(String),
    TooManyPermissions,
    InvalidSize,
    InvalidManifest,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Manifest {
    pub id: String,
    pub title: String,
    pub permissions: Vec<String>,
    pub width: i64,
    pub height: i64,
}

pub fn valid_id(id: &str) -> bool {
    let b = id.as_bytes();
    (3..=48).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b[b.len() - 1].is_ascii_alphanumeric()
        && !id.contains("..")
        && !id.contains("--")
        && b.iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'-' | b'.'))
}

fn control(c: char) -> bool {
    let code = u32::from(c);
    let foundation_tag = code >> 16 == 14 && matches!(code & 255, 1 | 32..=127);
    c.is_control() || matches!(code, 0x2028 | 0x2029) || loom_motion::is_format(c) || foundation_tag
}

pub fn valid_title(title: &str) -> bool {
    if title.is_ascii() {
        return !title.is_empty()
            && title.len() <= MAX_TITLE_CHARACTERS
            && trimmed(title) == title
            && !title.bytes().any(|byte| byte.is_ascii_control());
    }
    !title.is_empty()
        && trimmed(title) == title
        && characters(title).nth(MAX_TITLE_CHARACTERS).is_none()
        && !title.chars().any(control)
}

pub fn valid_source(source: &str) -> bool {
    !source.is_empty() && source.len() <= MAX_SOURCE_BYTES && !source.contains('\0')
}

pub fn icon_size(data: &[u8]) -> Option<(u32, u32)> {
    if data.len() > MAX_ICON_BYTES || !data.starts_with(b"\x89PNG\r\n\x1a\n") || data.get(12..16)? != b"IHDR" {
        return None;
    }
    let width = u32::from_be_bytes(data.get(16..20)?.try_into().ok()?);
    let height = u32::from_be_bytes(data.get(20..24)?.try_into().ok()?);
    ((16..=1024).contains(&width) && (16..=1024).contains(&height)).then_some((width, height))
}

impl Manifest {
    pub fn new(
        id: &str,
        title: &str,
        permissions: &[&str],
        width: i64,
        height: i64,
        allowed: &[&str],
    ) -> Result<Self, Failure> {
        use Failure::*;
        if !valid_id(id) {
            return Err(InvalidId);
        }
        if !valid_title(title) {
            return Err(InvalidTitle);
        }
        let mut unique = Vec::new();
        for &permission in permissions {
            if let Err(index) = unique.binary_search_by(|p: &&str| order(p, permission)) {
                if unique.len() == MAX_PERMISSIONS {
                    return Err(TooManyPermissions);
                }
                unique.insert(index, permission);
            }
        }
        for &p in &unique {
            if !allowed.iter().any(|a| equal(p, a)) {
                return Err(UnknownPermission(characters(p).take(64).collect()));
            }
        }
        if !(240..=1600).contains(&width) || !(160..=1200).contains(&height) {
            return Err(InvalidSize);
        }
        Ok(Self {
            id: id.to_owned(),
            title: title.to_owned(),
            permissions: unique.into_iter().map(str::to_owned).collect(),
            width,
            height,
        })
    }

    pub fn parse(bytes: &[u8], allowed: &[&str]) -> Result<Self, Failure> {
        use Failure::InvalidManifest;
        if bytes.len() > MAX_MANIFEST_BYTES {
            return Err(InvalidManifest);
        }
        let object = json::object(bytes).ok_or(InvalidManifest)?;
        let Json::Object(ref fields) = object else { return Err(InvalidManifest) };
        if fields.iter().any(|(key, _)| !matches!(key.as_str(), "id" | "title" | "permissions" | "width" | "height")) {
            return Err(InvalidManifest);
        }
        let id = object.get("id").and_then(Json::string).ok_or(InvalidManifest)?;
        let title = object.get("title").and_then(Json::string).ok_or(InvalidManifest)?;
        let permissions = match object.get("permissions") {
            Some(Json::Array(items)) => {
                items.iter().map(Json::string).collect::<Option<Vec<_>>>().ok_or(InvalidManifest)?
            }
            None => Vec::new(),
            _ => return Err(InvalidManifest),
        };
        let dimension = |key, default| {
            let Some(value) = object.get(key) else { return Ok(default) };
            let number = value.number().ok_or(InvalidManifest)?;
            let n = number.double();
            if n.fract() != 0.0 || n.abs() >= 100_000.0 {
                return Err(InvalidManifest);
            }
            if let Number::Decimal { negative, mantissa, exponent } = number
                && exponent < 0
            {
                let whole = 10u128.checked_pow(exponent.unsigned_abs()).map_or(0, |scale| mantissa / scale);
                let whole = i64::try_from(whole).map_err(|_| InvalidManifest)?;
                return Ok(if negative { -whole } else { whole });
            }
            Ok(n as i64)
        };
        Self::new(
            id,
            title,
            &permissions,
            dimension("width", DEFAULT_WIDTH)?,
            dimension("height", DEFAULT_HEIGHT)?,
            allowed,
        )
    }

    pub fn json(&self) -> String {
        let mut permissions = String::new();
        for (i, p) in self.permissions.iter().enumerate() {
            if i > 0 {
                permissions.push_str(",\n")
            }
            permissions.push_str("    ");
            permissions.push_str(&script_string(p));
        }
        format!(
            "{{\n  \"height\" : {},\n  \"id\" : {},\n  \"permissions\" : [\n{}\n  ],\n  \"title\" : {},\n  \"width\" : {}\n}}",
            self.height,
            script_string(&self.id),
            permissions,
            script_string(&self.title),
            self.width
        )
    }
}
