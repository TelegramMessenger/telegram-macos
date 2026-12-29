use crate::{Error, Error::InvalidXml, RulesReader};

pub(super) fn read(mut input: &str, reader: &mut RulesReader) -> Result<(), Error> {
    let mut path = Vec::new();
    while let Some((text, tail)) = input.split_once('<') {
        if tail.starts_with("!--") {
            input = tail.split_once("-->").ok_or(InvalidXml)?.1;
            continue;
        }
        let (tag, rest) = tail.split_once('>').ok_or(InvalidXml)?;
        input = rest;
        if tag.starts_with(['!', '?']) {
            continue;
        }
        let closing = tag.strip_prefix('/');
        let name = closing.unwrap_or(tag);
        let end = name.bytes().position(|c| c <= b' ' || c == b'/').unwrap_or(name.len());
        if end == 0 {
            return Err(InvalidXml);
        }
        let name = &name[..end];
        if closing.is_some() {
            if !path.pop().is_some_and(|open| telegram_characters::is_same(open, name)) {
                return Err(InvalidXml);
            }
            if matches!(name, "name" | "iso639Id" | "configItem") {
                reader.finish(&path, name, text);
            }
        } else if !tag.ends_with('/') {
            reader.begin(name);
            path.push(name);
        }
    }
    if !path.is_empty() {
        return Err(InvalidXml);
    }
    Ok(())
}
