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
        let name = closing
            .unwrap_or(tag)
            .split(|c| c <= ' ' || c == '/')
            .next()
            .filter(|s| !s.is_empty())
            .ok_or(InvalidXml)?;
        if closing.is_some() {
            if path.pop() != Some(name) {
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
