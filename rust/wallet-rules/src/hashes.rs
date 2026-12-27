use crate::{Refusal, lower, trim};
use telegram_characters::is_same;

pub fn message_hash(id: &str) -> Result<Option<&str>, Refusal> {
    if !id.is_ascii() {
        return Err(Refusal::CharacterBoundary);
    }
    for marker in [":ton:in:", ":ton:out:", ":nft:in:", ":nft:out:"] {
        if let Some((_, rest)) = id.rsplit_once(marker)
            && let Some(hash) = rest.split(':').find(|s| !s.is_empty())
        {
            return Ok(Some(hash));
        }
    }
    Ok(None)
}

pub fn normalized(value: &str) -> Result<Option<String>, Refusal> {
    let value = trim(value);
    let hex = value.strip_prefix("0x").or_else(|| value.strip_prefix("0X")).unwrap_or(value);
    if hex.len() == 64 && hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Ok(Some(hex.to_ascii_lowercase()));
    }
    let digits = value.trim_end_matches('=');
    if value.len() > 44 && digits.len() <= 43 {
        return Err(Refusal::Base64Padding);
    }
    if digits.len() != 43 || value.len() > 44 {
        return Ok(None);
    }
    let mut encoded = [b'='; 44];
    for (out, byte) in encoded.iter_mut().zip(digits.bytes()) {
        *out = match byte {
            b'-' => b'+',
            b'_' => b'/',
            _ => byte,
        };
    }
    let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let Some(last) = alphabet.iter().position(|&b| b == encoded[42]) else { return Ok(None) };
    encoded[42] = alphabet[last & !3];
    let mut bytes = [0; 33];
    if loom_wire_bytes::decode_base64_into(encoded.as_chunks().0, &mut bytes) != Some(32) {
        return Ok(None);
    }
    let mut result = String::with_capacity(64);
    for byte in &bytes[..32] {
        for digit in [byte >> 4, byte & 15] {
            result.push(b"0123456789abcdef"[usize::from(digit)] as char);
        }
    }
    Ok(Some(result))
}

pub fn matches(left: Option<&str>, right: Option<&str>) -> Result<bool, Refusal> {
    let (Some(left), Some(right)) = (left, right) else { return Ok(false) };
    if let Some(a) = normalized(left)?
        && let Some(b) = normalized(right)?
    {
        return Ok(a == b);
    }
    Ok(is_same(&lower(left), &lower(right)))
}
