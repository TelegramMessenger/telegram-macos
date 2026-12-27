use crate::{Error, MAX_INDEX};

pub const SIGNATURE_BYTES: usize = 64;

const PREFIX: &[u8] = b"<!-- telegram-loom-signature:\n";
const PADDING: usize = 2;

pub type Signature = [u8; SIGNATURE_BYTES];

pub fn signed_content(document: &[u8]) -> Result<(&[u8], Signature), Error> {
    if document.len() > MAX_INDEX {
        return Err(Error::new(format!("the index is over {MAX_INDEX} bytes")));
    }
    let (content, trailer) = split(document).ok_or_else(|| Error::new("the index is not signed"))?;
    let signature = read_trailer(trailer, content.len());
    Ok((content, signature.ok_or_else(|| Error::new("the index signature is malformed"))?))
}

fn split(document: &[u8]) -> Option<(&[u8], &str)> {
    let place = document.windows(PREFIX.len()).rposition(|window| window == PREFIX)?;
    let (content, rest) = document.split_at_checked(place)?;
    let trailer = str::from_utf8(rest.strip_prefix(PREFIX)?).ok()?;
    Some((content, trailer.strip_prefix('\u{FEFF}').unwrap_or(trailer)))
}

fn read_trailer(trailer: &str, content_size: usize) -> Option<Signature> {
    let mut lines = trailer.split('\n');
    let signature = lines.next()?.strip_prefix("edSignature: ")?;
    let size: i64 = lines.next()?.strip_prefix("length: ")?.parse().ok()?;
    let is_ended = lines.eq(["-->", ""]);
    if !is_ended || usize::try_from(size) != Ok(content_size) {
        return None;
    }
    decode_signature(signature)
}

pub(crate) fn decode_signature(text: &str) -> Option<Signature> {
    let digits = text.trim_end_matches('=');
    if text.len() < digits.len() + PADDING || digits.len() != SIGNATURE_BYTES.div_ceil(3) * 4 - PADDING {
        return None;
    }
    let mut signature = [0; SIGNATURE_BYTES];
    for (bytes, digits) in signature.chunks_mut(3).zip(digits.as_bytes().chunks(4)) {
        let mut bits = 0u32;
        for place in 0..4 {
            let digit = digits.get(place).map_or(Some(0), |digit| base64_digit(*digit))?;
            bits = bits << 6 | u32::from(digit);
        }
        let [_, unpacked @ ..] = bits.to_be_bytes();
        bytes.iter_mut().zip(unpacked).for_each(|(byte, unpacked)| *byte = unpacked);
    }
    Some(signature)
}

fn base64_digit(letter: u8) -> Option<u8> {
    Some(match letter {
        b'A'..=b'Z' => letter - b'A',
        b'a'..=b'z' => letter - b'a' + 26,
        b'0'..=b'9' => letter - b'0' + 52,
        b'+' => 62,
        b'/' => 63,
        _ => return None,
    })
}
