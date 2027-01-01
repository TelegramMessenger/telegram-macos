use super::{
    element::Element,
    tags::{attribute, decoded},
};
use telegram_emoji_glyphs::is_emoji_sequence;

const DEEPEST_INDENT: u8 = 8;
const LONGEST_CODE: usize = 12;
const LONGEST_NAME: usize = 100;

fn is_kind(tag: &[u8], kind: &[u8]) -> bool {
    attribute(tag, b"data-stringify-type") == Some(kind)
}

fn of_file(address: &[u8]) -> Option<String> {
    let file = address.rsplit(|&byte| byte == b'/').next()?.strip_suffix(b".png")?;
    let codes = str::from_utf8(file.strip_suffix(b"@2x").unwrap_or(file)).ok()?;
    let emoji = codes
        .split('-')
        .take(LONGEST_CODE + 1)
        .map(|code| u32::from_str_radix(code, 16).ok().and_then(char::from_u32))
        .collect::<Option<String>>()?;
    (emoji.chars().count() <= LONGEST_CODE && is_emoji_sequence(&emoji)).then_some(emoji)
}

pub(super) fn emoji(tag: &[u8]) -> Option<String> {
    if !is_kind(tag, b"emoji") {
        return None;
    }
    attribute(tag, b"src").and_then(of_file).or_else(|| {
        let name = decoded(attribute(tag, b"alt")?);
        let name = str::from_utf8(&name).ok()?;
        let is_named = name.len() > 2 && name.len() <= LONGEST_NAME && name.starts_with(':') && name.ends_with(':');
        is_named.then(|| name.to_owned())
    })
}

pub(super) fn is_paragraph_break(tag: &[u8]) -> bool {
    is_kind(tag, b"paragraph-break")
}

pub(super) fn indent(element: Element, tag: &[u8]) -> u8 {
    let key: &[u8] = match element {
        Element::Li => b"data-stringify-indent",
        Element::Ol | Element::Ul if attribute(tag, b"data-stringify-type").is_some() => b"data-indent",
        _ => return 0,
    };
    let level = attribute(tag, key).and_then(|value| str::from_utf8(value).ok()?.parse::<u8>().ok());
    level.unwrap_or(0).min(DEEPEST_INDENT)
}
