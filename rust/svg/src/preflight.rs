use crate::scan::is_blank;

const ENCODINGS: [&str; 4] = ["utf-8", "utf8", "us-ascii", "ascii"];

pub fn is_acceptable(data: &[u8], allows_doctype: bool) -> bool {
    str::from_utf8(data).is_ok_and(|text| {
        !text.contains('\0')
            && !text.contains("<!ENTITY")
            && (allows_doctype || !text.contains("<!DOCTYPE"))
            && has_known_encoding(text).unwrap_or(false)
    })
}

fn has_known_encoding(text: &str) -> Option<bool> {
    let text = text.trim_start_matches(|scalar: char| scalar == '\u{FEFF}' || scalar.is_whitespace());
    if !text.starts_with("<?xml") {
        return Some(true);
    }
    let (declaration, _) = text.split_once("?>")?;
    let Some((_, assignment)) = declaration.split_once("encoding") else {
        return Some(true);
    };
    let quoted = assignment.trim_matches(is_blank).strip_prefix('=')?.trim_matches(is_blank);
    let quote = quoted.chars().next().filter(|quote| matches!(quote, '"' | '\''))?;
    let (encoding, _) = quoted[1..].split_once(quote)?;
    Some(ENCODINGS.iter().any(|known| encoding.eq_ignore_ascii_case(known)))
}
