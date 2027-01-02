use crate::entities::style_entity;
use crate::scan::is_blank;

const ENCODINGS: [&str; 4] = ["utf-8", "utf8", "us-ascii", "ascii"];
const NAMESPACES: [&str; 2] = ["http://ns.adobe.com/", "http://www.w3.org/"];
const ASCII_COMPATIBLE_LEGACY_ENCODINGS: [&str; 2] = ["windows-1252", "iso-8859-1"];

pub fn is_acceptable(data: &[u8], allows_doctype: bool) -> bool {
    str::from_utf8(data).is_ok_and(|text| {
        !text.contains('\0')
            && text
                .split("<!ENTITY")
                .skip(1)
                .all(|entity| allows_doctype && (is_a_namespace(entity) || style_entity(entity).is_some()))
            && (allows_doctype || !text.contains("<!DOCTYPE"))
            && has_known_encoding(text).unwrap_or(false)
    })
}

fn is_a_namespace(entity: &str) -> bool {
    let Some((declaration, _)) = entity.split_once('>') else {
        return false;
    };
    let mut words = declaration.split_ascii_whitespace();
    let (Some(_), Some(value), None) = (words.next(), words.next(), words.next()) else {
        return false;
    };
    let address = value.strip_prefix('"').and_then(|value| value.strip_suffix('"'));
    address.is_some_and(|address| {
        NAMESPACES.iter().any(|start| address.starts_with(start)) && !address.contains(['"', '&', '%', '<'])
    })
}

fn has_known_encoding(text: &str) -> Option<bool> {
    let start = text.trim_start_matches(|scalar: char| scalar == '\u{FEFF}' || scalar.is_whitespace());
    let Some(rest) = start.strip_prefix("<?xml") else {
        return Some(true);
    };
    if rest.starts_with(|scalar: char| scalar.is_ascii_alphanumeric() || matches!(scalar, '-' | '_' | '.' | ':')) {
        return Some(true);
    }
    let (declaration, _) = start.split_once("?>")?;
    let Some((_, assignment)) = declaration.split_once("encoding") else {
        return Some(true);
    };
    let quoted = assignment.trim_matches(is_blank).strip_prefix('=')?.trim_matches(is_blank);
    let quote = quoted.chars().next().filter(|quote| matches!(quote, '"' | '\''))?;
    let (encoding, _) = quoted[1..].split_once(quote)?;
    Some(
        ENCODINGS.iter().any(|known| encoding.eq_ignore_ascii_case(known))
            || (ASCII_COMPATIBLE_LEGACY_ENCODINGS.iter().any(|known| encoding.eq_ignore_ascii_case(known))
                && text.is_ascii()),
    )
}
