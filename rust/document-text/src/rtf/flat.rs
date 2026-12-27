use super::{RichText, read};

fn word(bytes: &mut &[u8]) -> Option<usize> {
    let (value, rest) = bytes.split_first_chunk::<4>()?;
    *bytes = rest;
    Some(u32::from_le_bytes(*value) as usize)
}

fn content<'a>(bytes: &mut &'a [u8]) -> Option<&'a [u8]> {
    let size = word(bytes)?;
    let (data, rest) = bytes.split_at_checked(size)?;
    *bytes = rest;
    Some(data)
}

pub fn read_rtfd(data: &[u8], ask: impl FnMut(&[u8]) -> bool) -> Option<RichText> {
    let mut bytes = data.strip_prefix(b"rtfd\0\0\0\0\x03\0\0\0")?;
    let count = word(&mut bytes)?;
    if count == 0 || count > bytes.len() / 8 {
        return None;
    }
    let mut document = None;
    for i in 0..count {
        match content(&mut bytes)? {
            b"" => return None,
            b"TXT.rtf" if document.replace(i).is_some() => return None,
            _ => {}
        }
    }
    let index = document?;
    let (mut lengths, mut files) = bytes.split_at_checked(4 * count)?;
    let mut text = &[][..];
    for i in 0..count {
        let length = word(&mut lengths)?;
        if length == 0 {
            return None;
        }
        let (file, rest) = files.split_at_checked(length)?;
        if i == index {
            text = file
        }
        files = rest;
    }
    if !files.is_empty() || word(&mut text)? != 1 {
        return None;
    }
    let mut size = word(&mut text)?;
    if size == 0x8000_0000 {
        size = word(&mut text)?;
        content(&mut text)?;
    }
    if size != text.len() {
        return None;
    }
    read(text, true, ask)
}
