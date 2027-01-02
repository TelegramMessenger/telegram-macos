use crate::memory::Error;
use crate::scan::{find_byte, find_word};

const LONGEST_ENTITY: usize = 1024;
const LONGEST_ENTITY_NAME: usize = 62;
const MOST_ENTITIES: usize = 256;

pub fn style_entity(declaration: &str) -> Option<(&str, &str)> {
    let (declaration, _) = declaration.split_once('>')?;
    let (name, value) = declaration.trim_ascii().split_once(|scalar: char| scalar.is_ascii_whitespace())?;
    let value = value.trim_ascii_start().strip_prefix('"')?.strip_suffix('"')?;
    let is_name = name.len() <= LONGEST_ENTITY_NAME
        && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.' | b':'));
    let is_style = value.len() <= LONGEST_ENTITY
        && value.ends_with(';')
        && !value.contains(['"', '&', '%', '<'])
        && value.split_terminator(';').all(|part| {
            part.trim_ascii().is_empty()
                || part.split_once(':').is_some_and(|(property, value)| {
                    let property = property.trim_ascii();
                    !property.is_empty()
                        && property.bytes().all(|byte| byte.is_ascii_lowercase() || byte == b'-')
                        && !value.starts_with("//")
                })
        });
    (is_name && is_style).then_some((name, value))
}

pub fn with_style_entities(file: &[u8], longest: usize) -> Result<Option<Vec<u8>>, Error> {
    const DECLARATION: &[u8] = b"<!ENTITY";
    let mut entities = Vec::new();
    let mut end = 0;
    while entities.len() < MOST_ENTITIES
        && let Some(place) = find_word(file, end, DECLARATION)
        && let Some(close) = find_byte(file, place, b'>')
    {
        end = close + 1;
        if let Ok(declaration) = str::from_utf8(&file[place + DECLARATION.len()..end])
            && let Some(entity) = style_entity(declaration)
        {
            entities.push(entity);
        }
    }
    if entities.is_empty() {
        return Ok(None);
    }
    entities.sort_by_key(|&(name, _)| name);
    entities.dedup_by_key(|&mut (name, _)| name);
    let mut result = file[..end].to_vec();
    while let Some(place) = find_byte(file, end, b'&') {
        result.extend_from_slice(&file[end..place]);
        let rest = &file[place + 1..];
        let rest = &rest[..rest.len().min(LONGEST_ENTITY_NAME + 1)];
        let found = find_byte(rest, 0, b';').and_then(|length| {
            let place = entities.binary_search_by_key(&&rest[..length], |(name, _)| name.as_bytes()).ok()?;
            Some((length, entities[place].1))
        });
        let (value, skipped) = found.map_or((&b"&"[..], 1), |(length, value)| (value.as_bytes(), length + 2));
        result.extend_from_slice(value);
        end = place + skipped;
        if result.len() > longest {
            return Err(Error::Refused);
        }
    }
    result.extend_from_slice(&file[end..]);
    Ok(Some(result))
}
