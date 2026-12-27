#![forbid(unsafe_code)]

mod files;
mod html;

pub use files::{
    MAX_FILES, MAX_PAYLOAD_BYTES, decode_files, encode_files, is_local_item, is_share_item, normalize_path, valid_path,
};
pub use html::{decode_html, encode_html};
use std::borrow::Cow;

pub const MAX_TEXT_BYTES: usize = 16 << 20;

pub fn encode_unicode(text: &str) -> Vec<u8> {
    let breaks = text.bytes().filter(|&b| b == 10 || b == 13).count();
    let mut bytes = Vec::with_capacity((text.len() + breaks + 1) * 2);
    let mut cr = false;
    let mut rest = text;
    while !rest.is_empty() {
        if let Some(block) = rest.as_bytes().first_chunk::<16>()
            && !block.iter().fold(false, |any, &b| any | (b == 0) | (b == 10) | (b == 13) | (b >= 128))
        {
            bytes.extend_from_slice(block.map(|b| [b, 0]).as_flattened());
            rest = &rest[16..];
            cr = false;
            continue;
        }
        let mut end = 16.min(rest.len());
        while !rest.is_char_boundary(end) {
            end -= 1;
        }
        for unit in rest[..end].encode_utf16() {
            if unit == 0 {
                continue;
            }
            if unit == 13 || unit == 10 {
                if unit == 13 || !cr {
                    bytes.extend_from_slice(&[13, 0, 10, 0]);
                }
            } else {
                bytes.extend_from_slice(&unit.to_le_bytes());
            }
            cr = unit == 13;
        }
        rest = &rest[end..];
    }
    bytes.extend_from_slice(&[0, 0]);
    bytes
}

pub fn decode_unicode(data: &[u8]) -> Option<String> {
    if data.len() > MAX_TEXT_BYTES {
        return None;
    }
    let data = data.strip_prefix(&[255, 254]).unwrap_or(data);
    let mut pairs = data.as_chunks::<2>().0;
    let mut text = String::with_capacity(pairs.len());
    let mut cr = false;
    while !pairs.is_empty() {
        let mut count = pairs.len().min(16);
        if let Some(block) = pairs.first_chunk::<16>() {
            let units = block.map(u16::from_le_bytes);
            if !(cr && units[0] == 10) && !units.iter().fold(false, |any, &u| any | (u == 0) | (u == 13) | (u > 127)) {
                text.push_str(std::str::from_utf8(&units.map(|u| u as u8)).unwrap());
                pairs = &pairs[16..];
                cr = false;
                continue;
            }
            if (0xd800..=0xdbff).contains(&units[15]) {
                count -= 1;
            }
        }
        let units = pairs[..count].iter().copied().map(u16::from_le_bytes);
        for scalar in char::decode_utf16(units) {
            let c = scalar.unwrap_or(char::REPLACEMENT_CHARACTER);
            if c == '\0' {
                return Some(text);
            }
            if !cr || c != '\n' {
                text.push(if c == '\r' { '\n' } else { c });
            }
            cr = c == '\r';
        }
        pairs = &pairs[count..];
    }
    Some(text)
}

fn utf8(bytes: &[u8]) -> Option<&str> {
    #[cfg(not(target_vendor = "apple"))]
    let bytes = bytes.strip_prefix(&[239, 187, 191]).unwrap_or(bytes);
    std::str::from_utf8(bytes).ok()
}

pub fn decode_ansi(data: &[u8]) -> Option<Cow<'_, str>> {
    if data.len() > MAX_TEXT_BYTES {
        return None;
    }
    let bytes = data.split(|&b| b == 0).next()?;
    let text = std::str::from_utf8(bytes.strip_prefix(&[239, 187, 191]).unwrap_or(bytes)).ok()?;
    if !text.contains('\r') {
        return Some(Cow::Borrowed(text));
    }
    Some(Cow::Owned(text.replace("\r\n", "\n").replace('\r', "\n")))
}
